import Foundation
import Testing

@testable import CBOR

@Suite struct CBORDiagnosticNotationTests {

  // MARK: Integers

  @Test func integersAreDecimal() {
    #expect(CBORValue.unsigned(0).description == "0")
    #expect(CBORValue.unsigned(UInt64.max).description == "18446744073709551615")
    #expect(CBORValue.negative(0).description == "-1")
    #expect(CBORValue.negative(UInt64(Int64.max)).description == "-9223372036854775808")
    #expect(CBORValue.negative(UInt64.max - 1).description == "-18446744073709551615")
  }

  /// -1 - n for the largest n is -2^64, below every Swift integer type the
  /// package can use.
  @Test func minusTwoToTheSixtyFourIsWrittenOut() {
    #expect(CBORValue.negative(UInt64.max).description == "-18446744073709551616")
  }

  // MARK: Strings

  @Test func byteStringsAreLowercaseHex() {
    #expect(CBORValue.bytes(Data()).description == "h''")
    #expect(CBORValue.bytes(Data([0x01, 0x02, 0xFF])).description == "h'0102ff'")
    #expect(CBORValue.bytes(Data([0x00, 0x0A, 0xAB, 0xF0])).description == "h'000aabf0'")
  }

  @Test func quotesAndBackslashesAreEscaped() {
    #expect(CBORValue.text(#"say "\""#).description == #""say \"\\\"""#)
  }

  @Test func controlsWithAShortEscapeUseIt() {
    #expect(CBORValue.text("\u{08}\u{0C}\n\r\t\r\n").description == #""\b\f\n\r\t\r\n""#)
  }

  @Test func otherControlsAndDeleteAreUnicodeEscapes() {
    #expect(CBORValue.text("\u{00}\u{01}\u{07}\u{0B}\u{1B}\u{1F}\u{7F}").description == #""\u0000\u0001\u0007\u000b\u001b\u001f\u007f""#)
  }

  @Test func printableASCIIIsKept() {
    let printable = #" !#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[]^_`abcdefghijklmnopqrstuvwxyz{|}~"#
    #expect(CBORValue.text(printable).description == "\"" + printable + "\"")
  }

  /// Every scalar outside ASCII is escaped, so no C1 control, bidirectional
  /// override or invisible character reaches a log or a terminal.
  @Test func nonASCIIScalarsAreUnicodeEscapes() {
    #expect(CBORValue.text("\u{80}\u{9B}\u{E9}\u{6C34}").description == #""\u0080\u009b\u00e9\u6c34""#)
    #expect(CBORValue.text("\u{202E}\u{2066}\u{200B}\u{FEFF}\u{FFFF}").description == #""\u202e\u2066\u200b\ufeff\uffff""#)
    #expect(CBORValue.text("e\u{301}").description == #""e\u0301""#)
  }

  /// Above U+FFFF a scalar is its UTF-16 surrogate pair, as JSON writes it.
  @Test func scalarsAboveTheBMPAreSurrogatePairs() {
    #expect(CBORValue.text("\u{10000}").description == #""\ud800\udc00""#)
    #expect(CBORValue.text("\u{10151}").description == #""\ud800\udd51""#)
    #expect(CBORValue.text("a\u{1F600}b").description == #""a\ud83d\ude00b""#)
    #expect(CBORValue.text("\u{10FFFF}").description == #""\udbff\udfff""#)
  }

  // MARK: Floats

  static let floats: [(CBORValue, String)] = [
    (.double(0.1), "0.1"),
    (.float(0.1), "0.10000000149011612"),
    (.double(-2), "-2.0"),
    (.double(1e15), "1000000000000000.0"),
    (.double(1e16), "1.0e+16"),
    (.double(0.0001), "0.0001"),
    (.double(0.00001), "1.0e-5"),
    (.double(-1.5e-300), "-1.5e-300"),
    (.double(.leastNonzeroMagnitude), "5.0e-324"),
    (.double(.greatestFiniteMagnitude), "1.7976931348623157e+308"),
    (.float(.leastNonzeroMagnitude), "1.401298464324817e-45"),
    (.double(-0.0), "-0.0"),
    (.float(-0.0), "-0.0"),
    (.float(.infinity), "Infinity"),
    (.double(-.infinity), "-Infinity"),
  ]

  /// The shortest decimal that reads back as the same `Double`, with a
  /// fraction, and with an exponent that has a sign and no leading zeros.
  @Test(arguments: floats)
  func floatsReadAsFloats(value: CBORValue, diagnostic: String) {
    #expect(value.description == diagnostic)
  }

  /// Every NaN prints alike, whatever its sign, payload or width.
  @Test func everyNaNIsNaN() throws {
    let nans: [CBORValue] = [
      .double(.nan),
      .double(-.nan),
      .double(.signalingNaN),
      .double(Double(bitPattern: 0xFFF0_0000_0000_0001)),
      .float(.nan),
      .float(.signalingNaN),
      .float(Float(bitPattern: 0xFFC0_0001)),
      .raw(try CBORRawItem(hex("f97e01"))),
      .raw(try CBORRawItem(hex("f9fe00"))),
    ]
    for nan in nans {
      #expect(nan.description == "NaN")
    }
  }

  /// Random bit patterns print as a number that reads back as the same bits,
  /// in the spelling the notation asks for.
  @Test func randomFloatsReadBack() {
    var generator = CBORBehaviorTests.SplitMix64(seed: 0x0008_0949)
    for _ in 0..<5000 {
      let bits = generator.next()
      for value in [Double(bitPattern: bits), Double(Float(bitPattern: UInt32(truncatingIfNeeded: bits)))] where value.isFinite {
        let text = CBORValue.double(value).description
        #expect(Double(text)?.bitPattern == value.bitPattern, "\(text)")
        let parts = text.split(separator: "e")
        #expect(parts[0].contains("."), "\(text)")
        if parts.count == 2 {
          #expect(parts[1].first == "+" || parts[1].first == "-", "\(text)")
          #expect(parts[1].dropFirst().first != "0", "\(text)")
        }
      }
    }
  }

  // MARK: Containers, tags and simple values

  @Test func containersNestWithCommasAndColons() {
    let value: CBORValue = [1, [2, [3, []]], ["a": [:], -1: ["b": .null]], [[1, 2]: .tagged(3, "x")], [[]]]
    #expect(value.description == #"[1, [2, [3, []]], {"a": {}, -1: {"b": null}}, {[1, 2]: 3("x")}, [[]]]"#)
  }

  /// The example in the documentation and the README.
  @Test func theDocumentedExamplePrints() {
    let value: CBORValue = [1: .bytes(Data([0x01, 0xFF])), "a": [.double(2.5), .null]]
    #expect(value.description == #"{1: h'01ff', "a": [2.5, null]}"#)
  }

  @Test func mapEntriesKeepTheirOrder() {
    let value: CBORValue = ["z": 1, "a": 2, 0: 3]
    #expect(value.description == #"{"z": 1, "a": 2, 0: 3}"#)
  }

  @Test func tagsWrapTheirContent() {
    #expect(CBORValue.tagged(1, .tagged(2, 0)).description == "1(2(0))")
    #expect(CBORValue.tagged(UInt64.max, .undefined).description == "18446744073709551615(undefined)")
    #expect(CBORValue.tagged(24, .bytes(Data([0x01]))).description == "24(h'01')")
    #expect(CBORValue.tagged(0, [1, .tagged(2, [:])]).description == "0([1, 2({})])")
  }

  @Test func simpleValuesAreNamedOrNumbered() {
    #expect(CBORValue.bool(false).description == "false")
    #expect(CBORValue.bool(true).description == "true")
    #expect(CBORValue.null.description == "null")
    #expect(CBORValue.undefined.description == "undefined")
    #expect(CBORValue.simple(0).description == "simple(0)")
    #expect(CBORValue.simple(19).description == "simple(19)")
    #expect(CBORValue.simple(32).description == "simple(32)")
    #expect(CBORValue.simple(255).description == "simple(255)")
  }

  /// A value nested deeper than decoding accepts prints, as it encodes.
  @Test func aDeepBuiltValuePrints() {
    var value: CBORValue = ["a": 1]
    for _ in 0..<200 { value = [value] }
    #expect(value.description == String(repeating: "[", count: 200) + #"{"a": 1}"# + String(repeating: "]", count: 200))
  }

  /// The printer walks the encoding instead of the value; a recursive model
  /// over the value must agree on every container and separator.
  @Test func generatedValuesPrintAsTheRecursiveModelDoes() {
    func model(_ value: CBORValue) -> String {
      switch value {
      case .array(let elements): "[" + elements.map(model).joined(separator: ", ") + "]"
      case .map(let map): "{" + map.map { model($0.key) + ": " + model($0.value) }.joined(separator: ", ") + "}"
      case .tagged(let tag, let content): "\(tag)(" + model(content) + ")"
      default: value.description
      }
    }
    var generator = CBORBehaviorTests.SplitMix64(seed: 0x0CB0_8949)
    for _ in 0..<2000 {
      let value = CBORBehaviorTests.randomValue(&generator, depth: 0)
      #expect(value.description == model(value))
    }
  }

  // MARK: Other types

  @Test func aMapPrintsOnItsOwn() {
    let map: CBORMap = [1: "a", "b": [2, 3]]
    #expect(map.description == #"{1: "a", "b": [2, 3]}"#)
    #expect(CBORMap().description == "{}")
  }

  @Test func aSimpleValuePrintsOnItsOwn() {
    #expect(CBORSimpleValue(16).description == "simple(16)")
    #expect(CBORSimpleValue(rawValue: 255)?.description == "simple(255)")
  }

  /// `[_ 0, 1.0, 1.0, 1.0, (_ "a", "b"), {_ "c": null}]` with a one-byte head
  /// for 0 and 1.0 in half, single and double precision.
  static let rawItem = "9f 1800 f93c00 fa3f800000 fb3ff0000000000000 7f 6161 6162 ff bf 6163 f6 ff ff"

  /// A raw item prints as the value it holds, without its lengths' form or
  /// its heads' and floats' widths.
  @Test func aRawItemPrintsAsItsItem() throws {
    let item = try CBORRawItem(hex(Self.rawItem.filter { $0 != " " }))
    let expected = #"[0, 1.0, 1.0, 1.0, "ab", {"c": null}]"#
    #expect(item.description == expected)
    #expect(CBORValue.raw(item).description == expected)
    #expect(CBORValue.array([.raw(item), .raw(try CBORRawItem(hex("01")))]).description == "[" + expected + ", 1]")
  }

  /// A raw item that nests deeper than the default depth, which its creator
  /// allowed, prints in full, and on a 512 KB stack, since printing does not
  /// recurse. Under WASI both steps run on the main stack, since wasip1 has no
  /// threads.
  @Test func aRawItemDeeperThanTheDefaultDepthPrintsInFull() async throws {
    let depth = 10_000
    let bytes = Data(repeating: 0x81, count: depth) + Data(repeating: 0xC1, count: depth) + hex("a0")
    let expected = String(repeating: "[", count: depth) + String(repeating: "1(", count: depth) + "{}" + String(repeating: ")", count: depth) + String(repeating: "]", count: depth)
    // Checking 20,001 levels takes about 48 MB in a macOS debug build. The
    // rest is room for platforms with larger debug frames.
    let item = await Self.onThread(stackSize: 256 << 20) {
      try! CBORRawItem(bytes, options: CBORDecodingOptions(maxDepth: 2 * depth + 1))
    }
    let printed = await Self.onThread(stackSize: 512 * 1024) {
      (item.description, CBORValue.raw(item).description)
    }
    #expect(printed.0 == expected)
    #expect(printed.1 == expected)
  }

  /// `body`'s result, computed on a new thread with a stack of `stackSize` bytes.
  static func onThread<T: Sendable>(stackSize: Int, _ body: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
      let thread = Thread { continuation.resume(returning: body()) }
      thread.stackSize = stackSize
      #if os(WASI)
        thread.main()
      #else
        thread.start()
      #endif
    }
  }
}
