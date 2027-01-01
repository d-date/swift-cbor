import Foundation
import Testing

@testable import CBOR

@Suite struct CBORValueTests {

  // MARK: Integers

  /// One number is one value whatever Swift type it came from, which is what
  /// lets a COSE label be looked up with a literal.
  @Test func integersAreOneValuePerNumber() {
    #expect(CBORValue(1 as Int) == .unsigned(1))
    #expect(CBORValue(UInt64(1)) == 1)
    #expect(CBORValue(-1 as Int64) == .negative(0))
    #expect(CBORValue(Int64.min) == .negative(UInt64(Int64.max)))
  }

  @Test func integerAccessorsAnswerOnlyInRange() {
    #expect(CBORValue.negative(0).intValue == -1)
    #expect(CBORValue.negative(UInt64(Int64.max)).int64Value == Int64.min)
    #expect(CBORValue.negative(UInt64(Int64.max) + 1).int64Value == nil)
    #expect(CBORValue.unsigned(UInt64.max).uint64Value == UInt64.max)
    #expect(CBORValue.unsigned(UInt64.max).intValue == nil)
    #expect(CBORValue.negative(0).uint64Value == nil)
    #expect(CBORValue.bool(true).intValue == nil)
  }

  /// -2^64 is the last negative integer major type 1 can carry; it is not an
  /// `Int64`, so only the accessors refuse it.
  @Test func aNegativeIntegerBelowInt64MinIsKept() throws {
    let encoded = Data([0x3B, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
    let value = try CBORValue(decoding: encoded)

    #expect(value == .negative(UInt64.max))
    #expect(value.int64Value == nil)
    #expect(value.encoded == encoded)
  }

  // MARK: Maps

  /// A P-256 COSE_Key: {1: 2, -1: 1, -2: x, -3: y}.
  @Test func coseLabelsAreLookedUpWithLiterals() throws {
    let x = Data(repeating: 0xAA, count: 32)
    let y = Data(repeating: 0xBB, count: 32)
    var encoded = hex("a40102200121" + "5820")
    encoded += x
    encoded += hex("225820")
    encoded += y

    let key = try #require(try CBORValue(decoding: encoded).mapValue)

    #expect(key[1] == 2)
    #expect(key[-1] == 1)
    #expect(key[-2]?.bytesValue == x)
    #expect(key[-3]?.bytesValue == y)
    #expect(key[-4] == nil)
    #expect(key.keys == [1, -1, -2, -3])
  }

  /// Annex D's SessionEstablishment puts `eReaderKey` before `data`, which is
  /// neither lexicographic nor RFC 8949 deterministic order.
  @Test func entriesEncodeInTheOrderTheyAreWritten() {
    let value: CBORValue = ["eReaderKey": 1, "data": 2]

    // {"eReaderKey": 1, "data": 2}
    #expect(value.encoded == hex("a26a655265616465724b6579016464617461" + "02"))
  }

  @Test func entriesDecodeInWireOrder() throws {
    // {"data": 2, "eReaderKey": 1}
    let encoded = hex("a264646174610" + "26a655265616465724b657901")

    let map = try #require(try CBORValue(decoding: encoded).mapValue)

    #expect(map.keys == ["data", "eReaderKey"])
  }

  @Test func aRawItemIsNotAKey() {
    var map = CBORMap()
    #expect(throws: CBORError.unsupportedMapKey) { try map.append(.raw(CBORRawItem(Data([0x01]))), 1) }
    #expect(map.isEmpty)
  }

  @Test(arguments: [
    CBORValue.float(1), .double(1), .array([1]), .map([1: 2]), .tagged(24, .bytes(Data())), .simple(32), .undefined, .null,
  ])
  func anyOtherValueIsAKey(key: CBORValue) throws {
    var map = CBORMap()
    try map.append(key, 1)
    #expect(map[key] == 1)
    #expect(throws: CBORError.duplicateMapKey) { try map.append(key, 2) }
  }

  @Test func aRepeatedKeyIsRefused() {
    var map: CBORMap = [1: "a"]
    #expect(throws: CBORError.duplicateMapKey) { try map.append(1, "b") }
    #expect(map[1] == "a")
    // {1: 1, 1: 2}
    #expect(throws: CBORError.duplicateMapKey) { try CBORValue(decoding: Data([0xA2, 0x01, 0x01, 0x01, 0x02])) }
  }

  /// `true` and `1` are different keys, as are a text and a byte string with
  /// the same bytes.
  @Test func keysOfDifferentKindsStayApart() throws {
    let map: CBORMap = [true: 1, 1: 2, "a": 3, .bytes(Data("a".utf8)): 4]

    #expect(map.count == 4)
    #expect(map[true] == 1)
    #expect(map[1] == 2)
  }

  // MARK: Encoding

  @Test(
    arguments: [
      (CBORValue.unsigned(23), [0x17]),
      (.unsigned(24), [0x18, 0x18]),
      (.unsigned(255), [0x18, 0xFF]),
      (.unsigned(256), [0x19, 0x01, 0x00]),
      (.unsigned(65_536), [0x1A, 0x00, 0x01, 0x00, 0x00]),
      (.unsigned(0x1_0000_0000), [0x1B, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00]),
      (-1, [0x20]),
      (-25, [0x38, 0x18]),
      (CBORValue(Int64.min), [0x3B, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]),
      (.bytes(Data([0x01, 0x02])), [0x42, 0x01, 0x02]),
      ("a", [0x61, 0x61]),
      ([1, [2]], [0x82, 0x01, 0x81, 0x02]),
      (.tagged(24, .bytes(Data([0xA0]))), [0xD8, 0x18, 0x41, 0xA0]),
      (.simple(19), [0xF3]),
      (.simple(32), [0xF8, 0x20]),
      (false, [0xF4]),
      (true, [0xF5]),
      (.null, [0xF6]),
      (.undefined, [0xF7]),
      (.float(1.5), [0xFA, 0x3F, 0xC0, 0x00, 0x00]),
      (.double(1.5), [0xFB, 0x3F, 0xF8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]),
    ] as [(CBORValue, [UInt8])]
  )
  func encodesTheShortestForm(value: CBORValue, expected: [UInt8]) throws {
    #expect(value.encoded == Data(expected))
  }

  /// Pre-encoded bytes go into the output untouched, which is how a received
  /// SessionTranscript keeps the exact bytes both ends hash.
  @Test func anEncodedItemIsWrittenAsItIs() throws {
    let received = Data([0x83, 0xF6, 0xF6, 0xF6])
    let value: CBORValue = ["SessionTranscript", .raw(try CBORRawItem(received))]

    var expected = hex("8271") + Data("SessionTranscript".utf8)
    expected += received
    #expect(value.encoded == expected)
  }

  // MARK: Accessors

  @Test func accessorsReadTheShapeTheyName() throws {
    // {"docType": "org.iso.18013.5.1.mDL", "issuerSigned": 24(h'A0')}
    let value: CBORValue = ["docType": "org.iso.18013.5.1.mDL", "issuerSigned": .tagged(24, .bytes(Data([0xA0])))]
    let decoded = try CBORValue(decoding: value.encoded)

    #expect(decoded["docType"]?.textValue == "org.iso.18013.5.1.mDL")
    #expect(decoded["issuerSigned"]?.taggedValue(24)?.bytesValue == Data([0xA0]))
    #expect(decoded["issuerSigned"]?.taggedValue(18) == nil)
    #expect(decoded["docType"]?.bytesValue == nil)
    #expect(CBORValue.array([1])["docType"] == nil)
  }

  @Test func doubleValueReadsEitherFloatWidth() throws {
    #expect(CBORValue.double(1.5).doubleValue == 1.5)
    #expect(CBORValue.float(1.5).doubleValue == 1.5)
    #expect(CBORValue.double(0.1).doubleValue == 0.1)
    // The float nearest 0.1, exactly.
    #expect(CBORValue.float(0.1).doubleValue == 0.100000001490116119384765625)
    #expect(CBORValue.float(0.1).doubleValue != 0.1)
    #expect(CBORValue.float(-0.0).doubleValue?.sign == .minus)
    #expect(CBORValue.double(-0.0).doubleValue?.sign == .minus)
    #expect(CBORValue.float(-0.0).doubleValue == 0)
    #expect(CBORValue.float(.infinity).doubleValue == .infinity)
    #expect(CBORValue.double(-.infinity).doubleValue == -.infinity)
    #expect(CBORValue.double(.nan).doubleValue?.isNaN == true)
    #expect(CBORValue.float(.nan).doubleValue?.isNaN == true)
    // A half-precision -2, decoded to `.float`.
    #expect(try CBORValue(decoding: hex("f9c000")).doubleValue == -2)

    let signalling = try CBORValue(decoding: hex("fa7f800001"))
    #expect(signalling.doubleValue?.isNaN == true)
    #expect(signalling.doubleValue?.isSignalingNaN == false)
  }

  @Test(arguments: [
    CBORValue.unsigned(1), .negative(0), .bytes(Data([0x01])), "1.5", [.double(1.5)], [1: .double(1.5)],
    .tagged(1, .double(1.5)), .simple(32), .bool(true), .null, .undefined, .raw(try! CBORRawItem(Data([0x01]))),
  ])
  func doubleValueIsNilForEveryOtherCase(value: CBORValue) {
    #expect(value.doubleValue == nil)
  }
}
