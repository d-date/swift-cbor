import Foundation
import Testing

@testable import CBOR

@Suite struct CBORBehaviorTests {
  // MARK: Input

  @Test func anyContiguousBytesDecodeLikeData() throws {
    let item = hex("a26161016162820203")
    let expected = try CBORValue(decoding: item)
    let padded = Data([0xFF, 0xFF]) + item + Data([0xEE])

    #expect(try CBORValue(decoding: [UInt8](item)) == expected)
    #expect(try CBORValue(decoding: padded[2..<(2 + item.count)]) == expected)
    #expect(try item.withUnsafeBytes { try CBORValue(decoding: $0) } == expected)
    #expect(throws: CBORError.trailingBytes) { try CBORValue(decoding: padded[2...]) }
    #expect(throws: CBORError.truncated) { try CBORValue(decoding: [UInt8]()) }
  }

  // MARK: Options

  static let mdoc = CBORDecodingOptions(maxDepth: 32, allowsIndefiniteLength: false)

  @Test(arguments: ["5f 41 00 ff", "7f 61 61 ff", "9f ff", "bf ff", "9f 01 ff"])
  func mdocOptionsRejectIndefiniteLength(item: String) throws {
    let data = hex(item.filter { $0 != " " })
    #expect(throws: CBORError.indefiniteLengthNotAllowed) { try CBORValue(decoding: data, options: Self.mdoc) }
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
    #expect(throws: CBORError.nestingTooDeep) { try CBORValue(decoding: beyond, options: options) }
  }

  @Test func theDefaultDepthIsSixtyFour() throws {
    #expect(CBORDecodingOptions().maxDepth == 64)
    _ = try CBORValue(decoding: Data(repeating: 0x81, count: 63) + hex("80"))
    #expect(throws: CBORError.nestingTooDeep) { try CBORValue(decoding: Data(repeating: 0x81, count: 64) + hex("80")) }
  }

  /// Every level counts 16,384 elements or entries, as many as the bytes after it could hold, and the item inside the 64th level is too deep.
  @Test func deepContainersCountingEveryByteLeftFailOnTheirDepth() {
    let arrays = Data((0..<64).flatMap { _ in [0x99, 0x40, 0x00] as [UInt8] }) + Data(count: 16_384)
    let maps = Data((0..<64).flatMap { _ in [0xB9, 0x40, 0x00, 0x00] as [UInt8] }) + Data(count: 32_768)
    for data in [arrays, maps] {
      #expect(throws: CBORError.nestingTooDeep) { try CBORValue(decoding: data) }
      #expect(throws: CBORError.nestingTooDeep) { try CBORRawItem(data) }
    }
  }

  /// A Dispatch worker thread's 512 KB stack still decodes, compares, hashes and encodes a value at the default depth. Under WASI it runs on the main stack, since wasip1 has no threads.
  ///
  /// Deterministic encoding sorts maps of 64 entries with the sort's merge, which allocates, and copies up to 1,024 bytes of entries on the stack. It keeps the positions of the entries of every map it is writing in one room of 32 entries on the stack, which moves to a larger one on the heap when the maps open at once hold more: maps of 5 entries take 30 of the 32 over six levels and move it at the seventh, maps of 32 entries take all 32 at the first level and move it at the second, and maps of 64 entries move it at the first.
  @Test func theDefaultDepthFitsASmallStack() async throws {
    let deepestArray = Data(repeating: 0x81, count: 63) + hex("80")
    let deepestMap = Data((0..<31).flatMap { _ in [0xA1, 0x00] }) + hex("a0")
    // The 32 keys take 40 bytes and 31 of their values one byte each.
    let padding = CBORValue.bytes(Data(count: 950))
    #expect(Self.nestedMaps(count: 32, innermost: padding, levels: 1).sorted.encoded.count == 2 + 1_024)
    let sortedMaps = [Self.nestedMaps(count: 64), Self.nestedMaps(count: 32, innermost: padding), Self.nestedMaps(count: 5)]
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let thread = Thread {
        for data in [deepestArray, deepestMap] {
          let value = try! CBORValue(decoding: data)
          #expect(value == value)
          #expect(value.hashValue == value.hashValue)
          #expect(value.encoded == data)
          #expect(try! value.deterministicEncoding() == data)
        }
        for (value, sorted) in sortedMaps {
          #expect(try! CBORValue(decoding: value.encoded) == value)
          #expect(value.hashValue == sorted.hashValue)
          #expect(try! value.deterministicEncoding() == sorted.encoded)
          #expect(try! sorted.deterministicEncoding() == sorted.encoded)
        }
        continuation.resume()
      }
      thread.stackSize = 512 * 1024
      #if os(WASI)
        thread.main()
      #else
        thread.start()
      #endif
    }
  }

  /// Maps nested `levels` deep under their last key, by default so that the innermost items are at the default depth, each with the keys 0 to `count - 1` in an order that deterministic encoding changes; and the same maps with their keys in that encoding's order.
  ///
  /// The other keys hold 0, and the last key of the innermost map holds `innermost`.
  static func nestedMaps(count: Int, innermost: CBORValue = 0, levels: Int = CBORDecodingOptions.defaultMaxDepth - 1) -> (value: CBORValue, sorted: CBORValue) {
    // 37 is odd, so multiplying by it permutes the keys modulo a power of two.
    let shuffled = (0..<count).map { $0 * 37 % count }
    func map(_ keys: [Int], last: CBORValue) -> CBORValue {
      .map(try! CBORMap(keys.map { (CBORValue($0), $0 == count - 1 ? last : 0) }))
    }
    var value = innermost
    var sorted = innermost
    for _ in 0..<levels {
      value = map(shuffled, last: value)
      sorted = map(Array(0..<count), last: sorted)
    }
    return (value, sorted)
  }

  // MARK: Validity

  @Test(arguments: ["62 c3 28", "61 ff", "62 e2 82", "7f 61 61 62 c3 28 ff", "62 c0 80", "63 ed a0 80"])
  func invalidUTF8IsRejected(item: String) {
    #expect(throws: CBORError.invalidUTF8) { try CBORValue(decoding: hex(item.filter { $0 != " " })) }
  }

  /// A code point cannot be spread over two chunks (§3.2.3).
  @Test func aCodePointSplitBetweenChunksIsRejected() {
    #expect(throws: CBORError.invalidUTF8) { try CBORValue(decoding: hex("7f61c261a9ff")) }
    #expect(throws: CBORError.invalidUTF8) { try CBORValue(decoding: hex("7f62c3a9" + "61c3" + "61a9ff")) }
  }

  @Test func aByteOrderMarkIsKept() throws {
    let value = try CBORValue(decoding: hex("63efbbbf"))
    #expect(value.textValue?.unicodeScalars.count == 1)
    #expect(value.encoded == hex("63efbbbf"))
  }

  @Test(arguments: [
    "a2 01 01 01 02", "bf 01 01 01 02 ff", "a2 61 61 00 61 61 01", "a2 f9 7e00 01 f9 7e00 02", "a2 80 00 80 01",
    "a2 a2 01 02 03 04 00 a2 03 04 01 02 05", "a2 f9 3c00 01 fb 3ff0000000000000 02", "a2 f9 0000 01 f9 8000 02",
    "a2 f9 7e00 01 fa 7fc00000 02",
  ])
  func aDuplicateKeyIsRejected(item: String) {
    #expect(throws: CBORError.duplicateMapKey) { try CBORValue(decoding: hex(item.filter { $0 != " " })) }
  }

  @Test func aLargeMapKeepsToTheSameKeyRules() throws {
    var map = CBORMap()
    for index in 0..<20 { try map.append(CBORValue(index), .text("v\(index)")) }
    try map.append(.float(1.5), 1)
    try map.append("é", 2)

    #expect(map[CBORValue(13)] == "v13")
    #expect(map[.double(1.5)] == 1)
    #expect(map[.text("\u{65}\u{301}")] == nil)
    #expect(map[.text("é")] == 2)
    #expect(map[CBORValue(20)] == nil)
    #expect(throws: CBORError.duplicateMapKey) { try map.append(CBORValue(13), 0) }
    #expect(throws: CBORError.duplicateMapKey) { try map.append(.double(1.5), 0) }
    #expect(map.count == 22)
  }

  @Test func aDuplicateKeyInALargeDecodedMapIsRejected() throws {
    let distinct = Data([0xAC]) + Data((0..<12).flatMap { [UInt8($0), 0x00] })
    _ = try CBORValue(decoding: distinct)
    let repeated = Data([0xAD]) + Data((0..<12).flatMap { [UInt8($0), 0x00] }) + Data([0x03, 0x01])
    #expect(throws: CBORError.duplicateMapKey) { try CBORValue(decoding: repeated) }
    let floats = Data([0xAD]) + Data((0..<11).flatMap { [UInt8($0), 0x00] }) + hex("f93e00 00 fb3ff8000000000000 01".filter { $0 != " " })
    #expect(throws: CBORError.duplicateMapKey) { try CBORValue(decoding: floats) }
  }

  @Test func indefiniteStringsDecodeLikeDefiniteOnes() throws {
    #expect(try CBORValue(decoding: hex("5fff")) == .bytes(Data()))
    #expect(try CBORValue(decoding: hex("5f4040ff")) == .bytes(Data()))
    #expect(try CBORValue(decoding: hex("7f6061 61ff".filter { $0 != " " })) == "a")
    #expect(try CBORValue(decoding: hex("5f42010243030405ff")) == CBORValue.bytes(hex("0102030405")))
  }

  @Test func halfPrecisionNaNKeepsItsPayload() throws {
    for (half, single) in [("f97e01", 0x7FC0_2000 as UInt32), ("f9fe00", 0xFFC0_0000)] {
      guard case .float(let value) = try CBORValue(decoding: hex(half)) else {
        Issue.record("\(half) did not decode to a float")
        continue
      }
      #expect(value.bitPattern == single)
    }
  }

  /// No tag is known, so what a tag holds is not checked (§5.3.2): tag 2 takes a byte string, tag 1 a number and tag 0 a text string.
  @Test(arguments: [("c201", CBORValue.tagged(2, 1)), ("c16161", .tagged(1, "a")), ("c000", .tagged(0, 0))])
  func aTagIsReadWhateverItHolds(item: String, value: CBORValue) throws {
    #expect(try CBORValue(decoding: hex(item)) == value)
    #expect(try value.deterministicEncoding() == hex(item))
  }

  // MARK: Keys and equality

  /// Arrays, maps and tags as keys, in maps of 6 to 12 entries: either side of the size at which a map indexes its keys.
  @Test func containerKeysAreFoundAndRepeatsRefused() throws {
    let keys: [CBORValue] = [0, [1, 2], [1: [2]], "a", .tagged(1, .float(1.5)), .tagged(2, [3: 4])]
    let entries = keys.enumerated().map { ($1, CBORValue($0)) } + (6..<12).map { ([CBORValue($0)], CBORValue($0)) }
    for count in 6...entries.count {
      let map = try CBORMap(entries.prefix(count))
      #expect(map[[1, 2]] == 1)
      #expect(map[[1: [2]]] == 2)
      #expect(map["a"] == 3)
      // Equal under §5.6.1, though written in another width.
      #expect(map[.tagged(1, .double(1.5))] == 4)
      #expect(map[[1, 3]] == nil)
      #expect(map[.tagged(3, [3: 4])] == nil)

      var appended = map
      #expect(throws: CBORError.duplicateMapKey) { try appended.append(.tagged(1, .double(1.5)), 9) }
      #expect(throws: CBORError.duplicateMapKey) { try appended.append([1: [2]], 9) }
      #expect(appended == map)
      try appended.append([1, 3], 9)
      #expect(appended[[1, 3]] == 9)
      #expect(appended[.tagged(2, [3: 4])] == 5)

      let reversed = try CBORMap(entries.prefix(count).reversed())
      #expect(reversed == map)
      #expect(reversed.hashValue == map.hashValue)
      let changed = try CBORMap(entries.prefix(count).map { ($0, $0 == [1, 2] ? 9 : $1) })
      #expect(changed != map)
    }
  }

  /// 62 maps of eight entries, each the first key of the next, beside seven tag keys. A repeated tag key at any level is still refused.
  @Test(arguments: [nil, 0, 61])
  func mapsNestedAsKeysBesideTagKeys(repeatingAt level: Int?) throws {
    var item: [UInt8] = [0x44, 1, 2, 3, 4]
    for index in 0..<62 {
      let tags: [UInt8] = [1, 2, 3, 4, 5, 6, index == level ? 6 : 7]
      item = [0xA8] + item + [0x00] + tags.flatMap { [0xC0 | $0, 0x00, 0x00] }
    }
    let data = Data(item)
    guard level == nil else {
      #expect(throws: CBORError.duplicateMapKey) { try CBORValue(decoding: data) }
      #expect(throws: CBORError.duplicateMapKey) { try CBORRawItem(data) }
      return
    }
    let value = try CBORValue(decoding: data)
    #expect(value.encoded == data)
    #expect(try CBORValue(decoding: value.encoded) == value)
    _ = try CBORRawItem(data)
  }

  @Test func aNaNKeyIsFoundAgain() throws {
    let map: CBORMap = [.float(.nan): 1]
    #expect(map[.float(.nan)] == 1)
    #expect(map[.double(.nan)] == 1)
    #expect(Set([CBORValue.double(.nan), .double(.nan)]).count == 1)
  }

  /// §5.6.1: one number is one value in any width, and `-0.0` is `0.0`.
  @Test func floatsCompareByNumber() {
    let equal: [(CBORValue, CBORValue)] = [(.float(1), .double(1)), (.double(0), .double(-0.0)), (.float(-0.0), .double(0))]
    for (a, b) in equal {
      #expect(a == b)
      #expect(a.hashValue == b.hashValue)
    }
    #expect(CBORValue.float(1.1) != .double(1.1))
    #expect(CBORValue.float(1) != .unsigned(1))
  }

  /// §5.6.1 as erratum 8589 corrects it: NaNs are equal when their signs and their significands are, in any width.
  @Test func aNaNIsKnownByItsSignAndSignificand() throws {
    let positive = try ["f97e00", "fa7fc00000", "fb7ff8000000000000"].map { try CBORValue(decoding: hex($0)) }
    let negative = try ["f9fe00", "faffc00000", "fbfff8000000000000"].map { try CBORValue(decoding: hex($0)) }
    for widths in [positive, negative] {
      for a in widths {
        for b in widths {
          #expect(a == b)
          #expect(a.hashValue == b.hashValue)
        }
      }
    }
    for a in positive {
      for b in negative {
        #expect(a != b)
      }
    }
  }

  @Test func aNaNPayloadKeepsItsSign() {
    let signalling = CBORValue.float(Float(bitPattern: 0x7F80_0001))
    let wide = CBORValue.double(Double(bitPattern: 0x7FF0_0000_2000_0000))
    #expect(signalling == wide)
    #expect(signalling.hashValue == wide.hashValue)
    #expect(signalling != .float(Float(bitPattern: 0xFF80_0001)))
    #expect(signalling != .double(Double(bitPattern: 0xFFF0_0000_2000_0000)))
    #expect(CBORValue.float(Float(bitPattern: 0x7FC0_0001)) != .float(Float(bitPattern: 0xFFC0_0001)))
    #expect(CBORValue.double(Double(bitPattern: 0x7FF0_0000_0000_0001)) != .double(Double(bitPattern: 0xFFF0_0000_0000_0001)))
    #expect(CBORValue.float(Float(bitPattern: 0x7FC0_0000)) != .float(Float(bitPattern: 0x7FC0_0001)))
  }

  @Test func nanKeysOfBothSignsDecode() throws {
    let map = try #require(try CBORValue(decoding: hex("a2f97e0001f9fe0002")).mapValue)
    #expect(map.count == 2)
    #expect(map[.double(Double(bitPattern: 0x7FF8_0000_0000_0000))] == 1)
    #expect(map[.double(Double(bitPattern: 0xFFF8_0000_0000_0000))] == 2)
    #expect(throws: CBORError.duplicateMapKey) { try CBORValue(decoding: hex("a2f97e0001fa7fc0000002")) }
    #expect(throws: CBORError.duplicateMapKey) { try CBORValue(decoding: hex("a2f9fe0001fbfff800000000000002")) }
  }

  /// Either side of the size at which a map indexes its keys.
  @Test func aMapHoldsANaNOfEachSign() throws {
    let entries = [(CBORValue.float(Float(bitPattern: 0x7FC0_0000)), CBORValue(1)), (.float(Float(bitPattern: 0xFFC0_0000)), 2)] + (3..<12).map { (CBORValue($0), CBORValue($0)) }
    for count in 2...entries.count {
      var map = try CBORMap(entries.prefix(count))
      #expect(map[.double(Double(bitPattern: 0x7FF8_0000_0000_0000))] == 1)
      #expect(map[.double(Double(bitPattern: 0xFFF8_0000_0000_0000))] == 2)
      #expect(throws: CBORError.duplicateMapKey) { try map.append(.double(Double(bitPattern: 0xFFF8_0000_0000_0000)), 9) }
      #expect(map.count == count)
    }
  }

  @Test func mapsCompareAsSetsOfPairs() {
    let map: CBORMap = [1: 2, 3: 4]
    let reordered: CBORMap = [3: 4, 1: 2]
    #expect(map == reordered)
    #expect(map.hashValue == reordered.hashValue)
    #expect(CBORValue.map(map).encoded != CBORValue.map(reordered).encoded)
    #expect(map != [1: 2, 3: 5])
    #expect(map != [1: 2])
    #expect(map != [1: 2, 3: 4, 5: 6])
  }

  static let one = try! CBORRawItem(hex("01"))

  @Test(arguments: [CBORValue.array([.raw(one)]), .tagged(1, .raw(one)), .map([1: .raw(one)])])
  func aKeyHoldingARawItemIsRefused(key: CBORValue) {
    var map = CBORMap()
    #expect(throws: CBORError.unsupportedMapKey) { try map.append(key, 1) }
  }

  @Test func onlySimpleValuesWithoutACaseOfTheirOwnExist() {
    for value in 20...31 {
      #expect(CBORSimpleValue(rawValue: UInt8(value)) == nil)
    }
    #expect(CBORSimpleValue(rawValue: 19)?.rawValue == 19)
    #expect(CBORSimpleValue(rawValue: 32)?.rawValue == 32)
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

  /// Bignums stay tags, as in the basic generic data model (§3.4.3): none is the integer of its value, and none is rewritten.
  @Test func aBignumIsATagAndNotAnInteger() throws {
    let five = CBORValue.tagged(2, .bytes(Data([5])))
    #expect(five != 5)
    #expect(five != .tagged(2, .bytes(Data([0, 5]))))
    #expect(CBORValue.tagged(3, .bytes(Data())) != -1)
    // {5: 1, 2(h'05'): 2, 2(h'0005'): 3}, three keys that erratum 9435 would make one.
    let map = try #require(try CBORValue(decoding: hex("a3" + "0501" + "c2410502" + "c242000503")).mapValue)
    #expect(map.count == 3)
    #expect(map[5] == 1)
    #expect(map[five] == 2)
    for item in ["c24105", "c2420005", "c240", "c34100"] {
      #expect(try CBORValue(decoding: hex(item)).deterministicEncoding() == hex(item), "\(item)")
    }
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
    // Maps of 33 entries move the room for where entries were written from the stack to the heap at the first level and to a larger allocation there at the second, and maps of 5 entries at the seventh level and the thirteenth.
    for (value, sorted) in [Self.nestedMaps(count: 33, levels: 3), Self.nestedMaps(count: 5, levels: 14)] {
      #expect(try value.deterministicEncoding() == sorted.encoded)
    }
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
    (.double(Double(bitPattern: 0x7FF0_0400_0000_0000)), "f97c01"),
    (.double(Double(bitPattern: 0xFFF0_0400_0000_0000)), "f9fc01"),
    (.double(Double(bitPattern: 0x7FF0_0000_2000_0000)), "fa7f800001"),
    (.double(Double(bitPattern: 0x7FF0_0000_0000_0001)), "fb7ff0000000000001"),
    (.float(.greatestFiniteMagnitude), "fa7f7fffff"),
  ]

  @Test(arguments: shortestFloats)
  func floatsUseTheShortestExactWidth(value: CBORValue, expected: String) throws {
    #expect(try value.deterministicEncoding() == hex(expected))
  }

  @Test func nanKeysOfBothSignsAreBothWritten() throws {
    let map = try CBORMap([(.double(Double(bitPattern: 0xFFF8_0000_0000_0000)), 2), (.float(Float(bitPattern: 0x7FC0_0000)), 1)])
    #expect(try CBORValue.map(map).deterministicEncoding() == hex("a2f97e0001f9fe0002"))
  }

  @Test func floatKeysOfOneValueCollide() throws {
    var map = CBORMap()
    try map.append(.float(1), "a")
    #expect(throws: CBORError.duplicateMapKey) { try map.append(.double(1), "b") }
  }

  @Test func rawItemsMustAlreadyBeDeterministic() throws {
    #expect(try CBORValue.array([.raw(CBORRawItem(hex("a201020304")))]).deterministicEncoding() == hex("81a201020304"))
    for item in ["a203040102", "1801", "9fff", "fa3f800000"] {
      let raw = try CBORRawItem(hex(item))
      #expect(throws: CBORError.notDeterministic, "\(item)") { try CBORValue.raw(raw).deterministicEncoding() }
    }
    // Read back at the default depth to be checked.
    let deep = try CBORRawItem(Data(repeating: 0x81, count: 64) + hex("80"), options: CBORDecodingOptions(maxDepth: 65))
    #expect(CBORValue.raw(deep).encoded == deep.bytes)
    #expect(throws: CBORError.nestingTooDeep) { try CBORValue.raw(deep).deterministicEncoding() }
  }

  /// What `.raw` can write is one well-formed item, so an empty or broken one cannot be made.
  @Test func aRawItemIsExactlyOneWellFormedItem() throws {
    #expect(throws: CBORError.truncated) { try CBORRawItem(Data()) }
    #expect(throws: CBORError.truncated) { try CBORRawItem(hex("82 01".filter { $0 != " " })) }
    #expect(throws: CBORError.trailingBytes) { try CBORRawItem(hex("0102")) }
    #expect(throws: CBORError.trailingBytes) { try CBORRawItem(hex("80 a0".filter { $0 != " " })) }
    for broken in ["ff", "1c", "81ff", "5f00ff"] {
      let error = #expect(throws: CBORError.self, "\(broken)") { try CBORRawItem(hex(broken)) }
      #expect(error?.isMalformed == true, "\(broken) threw \(String(describing: error))")
    }
    #expect(throws: CBORError.invalidUTF8) { try CBORRawItem(hex("62c328")) }
    #expect(throws: CBORError.duplicateMapKey) { try CBORRawItem(hex("a201010102")) }
    #expect(throws: CBORError.indefiniteLengthNotAllowed) { try CBORRawItem(hex("9fff"), options: Self.mdoc) }
    #expect(throws: CBORError.nestingTooDeep) { try CBORRawItem(hex("818180"), options: CBORDecodingOptions(maxDepth: 2)) }

    #expect(try CBORRawItem(hex("9f0102ff")).bytes == hex("9f0102ff"))
    let padded = hex("ff01ff")
    let slice = try CBORRawItem(padded[1..<2])
    #expect(slice.bytes == hex("01"))
    #expect(slice.bytes.startIndex == 0)
    #expect(try CBORRawItem([0xF6] as [UInt8]).bytes == hex("f6"))
  }

  /// Input that breaks two rules, here a repeated key whose value is a stray break, throws one case whether it is decoded or kept raw.
  @Test(arguments: ["a2 01 00 01 ff", "bf 01 00 01 ff"])
  func aRawItemThrowsWhatDecodingThrows(item: String) {
    let bytes = hex(item.filter { $0 != " " })
    let decoding = #expect(throws: CBORError.self) { try CBORValue(decoding: bytes) }
    let raw = #expect(throws: CBORError.self) { try CBORRawItem(bytes) }
    #expect(decoding?.isMalformed == true)
    #expect(raw == decoding)
  }

  @Test func aRawItemRoundTripsThroughEncoded() throws {
    let item = try CBORRawItem(hex("9f0102ff"))
    #expect(CBORValue.raw(item).encoded == item.bytes)
    let value: CBORValue = [.raw(item), 3]
    #expect(value.encoded == hex("829f0102ff03"))
    #expect(try CBORValue(decoding: value.encoded) == [[1, 2], 3])
  }

  /// Raw items compare by their bytes, not by the value they encode.
  @Test func rawItemsCompareByTheirBytes() throws {
    let short = try CBORRawItem(hex("01"))
    let long = try CBORRawItem(hex("1801"))
    #expect(short == (try CBORRawItem(Data([0x01]))))
    #expect(short != long)
    #expect(CBORValue.raw(short) == .raw(try CBORRawItem(hex("01"))))
    #expect(CBORValue.raw(short).hashValue == CBORValue.raw(try CBORRawItem(hex("01"))).hashValue)
    #expect(CBORValue.raw(short) != .raw(long))
    #expect(CBORValue.raw(short) != .unsigned(1))
  }

  /// `[1, {"b": h'…', "a": 0}]` encoded in `size` bytes, either side of the 4096 bytes past which the output buffer is not zeroed first.
  @Test(arguments: [4095, 4096, 4097])
  func itemsAroundAPageAreWrittenByteForByte(size: Int) throws {
    let padding = Data((0..<size - 11).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 1) })
    var map = CBORMap()
    try map.append("b", .bytes(padding))
    try map.append("a", 0)
    let value = CBORValue.array([1, .map(map)])
    let length = [UInt8(padding.count >> 8), UInt8(padding.count & 0xFF)]
    let b = [0x61, 0x62, 0x59] + length + padding
    let a: [UInt8] = [0x61, 0x61, 0x00]

    #expect(value.encoded == Data([0x82, 0x01, 0xA2] + b + a))
    #expect(try value.deterministicEncoding() == Data([0x82, 0x01, 0xA2] + a + b))
  }

  /// The check the README gives for deterministically encoded input.
  static func isDeterministic(_ item: String) throws -> Bool {
    let bytes = hex(item)
    return try CBORValue(decoding: bytes).deterministicEncoding() == bytes
  }

  @Test(arguments: ["1801", "d80101", "fa3f800000", "fb3ff0000000000000", "fa7fc00000", "9f01ff", "5f4101ff", "a202010101", "a202000100"])
  func encodingAgainFindsWhatIsNotDeterministic(item: String) throws {
    #expect(try !Self.isDeterministic(item))
  }

  /// §4.1 keeps a NaN's payload, and rules a tag adds are not checked.
  @Test(arguments: ["a201020304", "f97e01", "fa7fc00001", "c24105", "c2420005", "c240", "c201"])
  func encodingAgainPassesWhatItDoesNotRead(item: String) throws {
    #expect(try Self.isDeterministic(item))
  }

  @Test func encodingAgainThrowsWhatDecodingThrows() {
    #expect(throws: CBORError.duplicateMapKey) { try Self.isDeterministic("a201010102") }
    #expect(throws: CBORError.invalidUTF8) { try Self.isDeterministic("6180") }
    #expect(throws: CBORError.trailingBytes) { try Self.isDeterministic("0102") }
    #expect(throws: CBORError.nestingTooDeep) { try Self.isDeterministic(String(repeating: "81", count: 64) + "80") }
    let error = #expect(throws: CBORError.self) { try Self.isDeterministic("ff") }
    #expect(error?.isMalformed == true)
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

      let deterministic = try value.deterministicEncoding()
      let again = try CBORValue(decoding: deterministic)
      #expect(again == value)
      #expect(try again.deterministicEncoding() == deterministic)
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
