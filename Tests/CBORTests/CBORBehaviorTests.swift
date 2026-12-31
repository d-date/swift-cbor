import Foundation
import Testing

@testable import CBOR

@Suite struct CBORBehaviorTests {
  // MARK: Options

  static let mdoc = CBORDecodingOptions(maxDepth: 32, allowsIndefiniteLength: false)

  @Test(arguments: ["5f 41 00 ff", "7f 61 61 ff", "9f ff", "bf ff", "9f 01 ff"])
  func mdocOptionsRejectIndefiniteLength(item: String) throws {
    let data = hex(item.filter { $0 != " " })
    #expect(throws: CBORError.self) { try CBORValue(decoding: data, options: Self.mdoc) }
    _ = try CBORValue(decoding: data)
  }

  @Test func indefiniteLengthIsOffByRequestOnly() throws {
    #expect(CBORDecodingOptions().allowsIndefiniteLength)
    #expect(try CBORValue(decoding: hex("9fff"), options: CBORDecodingOptions(allowsIndefiniteLength: true)) == [])
  }

  @Test(arguments: [(32, 32), (64, 64), (1, 1), (5, 5)])
  func nestingDeeperThanMaxDepthIsRejected(depth: Int, maxDepth: Int) throws {
    let options = CBORDecodingOptions(maxDepth: maxDepth)
    let within = Data(repeating: 0x81, count: depth - 1) + hex("80")
    let beyond = Data(repeating: 0x81, count: depth) + hex("80")

    _ = try CBORValue(decoding: within, options: options)
    #expect(throws: CBORError.self) { try CBORValue(decoding: beyond, options: options) }
  }

  @Test func theDefaultDepthIsSixtyFour() throws {
    #expect(CBORDecodingOptions().maxDepth == 64)
    _ = try CBORValue(decoding: Data(repeating: 0x81, count: 63) + hex("80"))
    #expect(throws: CBORError.self) { try CBORValue(decoding: Data(repeating: 0x81, count: 64) + hex("80")) }
  }

  /// A Dispatch worker thread's 512 KB stack still decodes, compares, hashes
  /// and encodes a value at the default depth.
  @Test func theDefaultDepthFitsASmallStack() async throws {
    let deepestArray = Data(repeating: 0x81, count: 63) + hex("80")
    let deepestMap = Data((0..<31).flatMap { _ in [0xA1, 0x00] }) + hex("a0")
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let thread = Thread {
        for data in [deepestArray, deepestMap] {
          let value = try! CBORValue(decoding: data)
          #expect(value == value)
          #expect(value.hashValue == value.hashValue)
          #expect(value.encoded == data)
          #expect(try! value.deterministicEncoding() == data)
        }
        continuation.resume()
      }
      thread.stackSize = 512 * 1024
      thread.start()
    }
  }

  // MARK: Validity

  @Test(arguments: ["62 c3 28", "61 ff", "63 e2 82", "7f 61 61 62 c3 28 ff", "62 c0 80", "63 ed a0 80"])
  func invalidUTF8IsRejected(item: String) {
    #expect(throws: CBORError.self) { try CBORValue(decoding: hex(item.filter { $0 != " " })) }
  }

  /// A code point cannot be spread over two chunks (§3.2.3).
  @Test func aCodePointSplitBetweenChunksIsRejected() {
    #expect(throws: CBORError.self) { try CBORValue(decoding: hex("7f61c261a9ff")) }
    #expect(throws: CBORError.self) { try CBORValue(decoding: hex("7f62c3a9" + "61c3" + "61a9ff")) }
  }

  @Test func aByteOrderMarkIsKept() throws {
    let value = try CBORValue(decoding: hex("63efbbbf"))
    #expect(value.textValue?.unicodeScalars.count == 1)
    #expect(value.encoded == hex("63efbbbf"))
  }

  @Test(arguments: ["a2 01 01 01 02", "bf 01 01 01 02 ff", "a2 61 61 00 61 61 01", "a2 f9 7e00 01 f9 7e00 02", "a2 80 00 80 01"])
  func aDuplicateKeyIsRejected(item: String) {
    #expect(throws: CBORError.self) { try CBORValue(decoding: hex(item.filter { $0 != " " })) }
  }

  @Test func indefiniteStringsDecodeLikeDefiniteOnes() throws {
    #expect(try CBORValue(decoding: hex("5fff")) == .bytes(Data()))
    #expect(try CBORValue(decoding: hex("5f4040ff")) == .bytes(Data()))
    #expect(try CBORValue(decoding: hex("7f6061 61ff".filter { $0 != " " })) == "a")
    #expect(try CBORValue(decoding: hex("5f42010243030405ff")) == CBORValue.bytes(hex("0102030405")))
  }

  @Test func halfPrecisionNaNKeepsItsPayload() throws {
    #expect(try CBORValue(decoding: hex("f97e01")) == .float(Float(bitPattern: 0x7FC0_2000)))
    #expect(try CBORValue(decoding: hex("f9fe00")) == .float(Float(bitPattern: 0xFFC0_0000)))
  }

  // MARK: Keys and equality

  @Test func aNaNKeyIsFoundAgain() throws {
    let map: CBORMap = [.float(.nan): 1, .double(.nan): 2]
    #expect(map[.float(.nan)] == 1)
    #expect(map[.double(.nan)] == 2)
    #expect(CBORValue.float(.nan) == .float(.nan))
    #expect(CBORValue.float(.nan).hashValue == CBORValue.float(.nan).hashValue)
    #expect(Set([CBORValue.double(.nan), .double(.nan)]).count == 1)
  }

  @Test func zeroAndNegativeZeroAreDifferentValues() {
    #expect(CBORValue.float(0) != .float(-0.0))
    #expect(CBORValue.double(0) != .double(-0.0))
    #expect(CBORValue.float(1) != .double(1))
    #expect(CBORValue.float(1) != .unsigned(1))
  }

  /// "é" written in one scalar and in two are different strings in CBOR.
  @Test func textIsComparedByItsBytes() throws {
    let composed = CBORValue.text("\u{e9}")
    let decomposed = CBORValue.text("e\u{301}")
    #expect(composed != decomposed)
    var map = CBORMap()
    try map.append(composed, 1)
    try map.append(decomposed, 2)
    #expect(map.count == 2)
  }

  // MARK: Deterministic encoding

  /// The order of §4.2.1's example.
  @Test func mapKeysAreSortedByTheirEncodings() throws {
    let sorted: [CBORValue] = [10, 100, -1, "z", "aa", [100], [-1], false]
    var shuffled = sorted
    shuffled.reverse()
    var map = CBORMap()
    for key in shuffled {
      try map.append(key, .null)
    }

    let encoded = try CBORValue.map(map).deterministicEncoding()

    #expect(try CBORValue(decoding: encoded).mapValue?.keys == sorted)
    #expect(CBORValue.map(map).encoded != encoded)
  }

  @Test func nestedMapsAreSortedToo() throws {
    let value: CBORValue = ["b": ["y": 1, "x": 2], "a": [["d": 1, "c": 2]]]
    #expect(try value.deterministicEncoding() == hex("a26161" + "81a2616302616401" + "6162a2617802617901"))
  }

  static let shortestFloats: [(CBORValue, String)] = [
    (CBORValue.double(1.5), "f93e00"),
    (.double(65504), "f97bff"),
    (.double(65505), "fa477fe100"),
    (.double(100_000), "fa47c35000"),
    (.double(1.1), "fb3ff199999999999a"),
    (.double(0x1p-24), "f90001"),
    (.double(0x1p-25), "fa33000000"),
    (.double(0x1p-14 - 0x1p-24), "f903ff"),
    (.double(-0.0), "f98000"),
    (.double(.nan), "f97e00"),
    (.double(-.infinity), "f9fc00"),
    (.double(.greatestFiniteMagnitude), "fb7fefffffffffffff"),
    (.double(Double(Float.leastNonzeroMagnitude)), "fa00000001"),
    (.float(Float(bitPattern: 0x7F80_0001)), "fa7f800001"),
    (.float(.greatestFiniteMagnitude), "fa7f7fffff"),
  ]

  @Test(arguments: shortestFloats)
  func floatsUseTheShortestExactWidth(value: CBORValue, expected: String) throws {
    #expect(try value.deterministicEncoding() == hex(expected))
  }

  @Test func floatKeysOfOneValueCollide() throws {
    var map = CBORMap()
    try map.append(.float(1), "a")
    try map.append(.double(1), "b")
    #expect(throws: CBORError.self) { try CBORValue.map(map).deterministicEncoding() }
    #expect(CBORValue.map(map).encoded == hex("a2fa3f8000006161fb3ff00000000000006162"))
  }

  @Test func rawItemsMustAlreadyBeDeterministic() throws {
    #expect(try CBORValue.array([.raw(hex("a201020304"))]).deterministicEncoding() == hex("81a201020304"))
    #expect(throws: CBORError.self) { try CBORValue.raw(hex("a203040102")).deterministicEncoding() }
    #expect(throws: CBORError.self) { try CBORValue.raw(hex("1801")).deterministicEncoding() }
    #expect(throws: CBORError.self) { try CBORValue.raw(hex("9fff")).deterministicEncoding() }
    #expect(throws: CBORError.self) { try CBORValue.raw(hex("ff")).deterministicEncoding() }
  }

  // MARK: Round trips

  @Test func generatedItemsRoundTrip() throws {
    var generator = SplitMix64(seed: 0x0CB0_8949)
    for _ in 0..<2000 {
      let value = Self.randomValue(&generator, depth: 0)
      let encoded = value.encoded
      let decoded = try CBORValue(decoding: encoded)
      #expect(decoded == value)
      #expect(decoded.encoded == encoded)

      if let deterministic = try? value.deterministicEncoding() {
        let again = try CBORValue(decoding: deterministic)
        #expect(try again.deterministicEncoding() == deterministic)
      }
    }
  }

  struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB
      return z ^ z >> 31
    }
  }

  static func randomValue(_ generator: inout SplitMix64, depth: Int) -> CBORValue {
    let integers: [UInt64] = [0, 1, 23, 24, 255, 256, 65535, 65536, 0xFFFF_FFFF, 0x1_0000_0000, .max]
    switch Int.random(in: 0..<(depth < 4 ? 13 : 9), using: &generator) {
    case 0: return .unsigned(integers.randomElement(using: &generator)!)
    case 1: return .negative(integers.randomElement(using: &generator)!)
    case 2: return .bytes(Data((0..<Int.random(in: 0..<30, using: &generator)).map { _ in UInt8.random(in: 0...255, using: &generator) }))
    case 3: return .text(String((0..<Int.random(in: 0..<8, using: &generator)).map { _ in ["a", "\u{e9}", "\u{6c34}", "\u{10151}", "\u{0}"].randomElement(using: &generator)! }.joined()))
    case 4: return .simple([0, 16, 19, 32, 255].randomElement(using: &generator)!)
    case 5: return [CBORValue.bool(true), .bool(false), .null, .undefined].randomElement(using: &generator)!
    case 6: return .float(Float(bitPattern: UInt32.random(in: 0...UInt32.max, using: &generator)))
    case 7: return .double(Double(bitPattern: UInt64.random(in: 0...UInt64.max, using: &generator)))
    case 8: return .double(Double(Int.random(in: -70_000...70_000, using: &generator)) / 4)
    case 9: return .array((0..<Int.random(in: 0..<4, using: &generator)).map { _ in randomValue(&generator, depth: depth + 1) })
    case 10:
      var map = CBORMap()
      for _ in 0..<Int.random(in: 0..<4, using: &generator) {
        try? map.append(randomValue(&generator, depth: depth + 1), randomValue(&generator, depth: depth + 1))
      }
      return .map(map)
    default: return .tagged(UInt64.random(in: 0...30, using: &generator), randomValue(&generator, depth: depth + 1))
    }
  }
}
