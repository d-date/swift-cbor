#if Serialization && canImport(Serialization)
  import CBOR
  import Foundation
  import Serialization
  import SerializationCBOR
  import Testing

  extension Data: @retroactive CommonSerializable {
    public func serialize(to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable) throws(SerializationError) {
      let bytes = [UInt8](self)
      try serializer.serializeBytes(bytes.span.bytes)
    }
  }

  private struct DataVisitor: DeserializationBytesVisitor {
    typealias DeserializedValue = Data

    func visitBytes(_ span: RawSpan) throws(DeserializationError) -> Data {
      span.withUnsafeBytes { Data($0) }
    }
  }

  extension Data: @retroactive CommonDeserializable {
    public static func deserialize(from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable) throws(DeserializationError) -> Data {
      try deserializer.deserializeBytes(DataVisitor())
    }
  }

  @CommonSerializable
  @CommonDeserializable
  enum Shade: Equatable {
    case dark
    case rgb(r: UInt8, g: UInt8, b: UInt8)
  }

  @CommonSerializable
  @CommonDeserializable
  struct Address: Equatable {
    let city: String
    let zip: UInt16
  }

  @CommonSerializable
  @CommonDeserializable
  struct Person: Equatable {
    let name: String
    let age: Int8
    let id: UInt64
    let balance: Int64
    let score: Double
    let ratio: Float
    let nickname: String?
    let tags: [String]
    let address: Address
    let photo: Data
    let shade: Shade
  }

  private let ann = Person(
    name: "Ann",
    age: -5,
    id: UInt64.max,
    balance: -1_000_000,
    score: 1.5,
    ratio: 0.25,
    nickname: nil,
    tags: ["a", "b"],
    address: Address(city: "Tokyo", zip: 1000),
    photo: Data([1, 2, 3]),
    shade: .rgb(r: 1, g: 2, b: 3)
  )

  private let annValue: CBORValue = [
    "name": "Ann",
    "age": .negative(4),
    "id": .unsigned(UInt64.max),
    "balance": .negative(999_999),
    "score": .double(1.5),
    "ratio": .float(0.25),
    "nickname": .null,
    "tags": ["a", "b"],
    "address": ["city": "Tokyo", "zip": 1000],
    "photo": .bytes(Data([1, 2, 3])),
    "shade": ["rgb": ["r": 1, "g": 2, "b": 3]],
  ]

  @Suite struct SerializationCBORTests {
    @Test func structRoundTrips() throws {
      let data = try CBORSerializer().serializeToData(ann)
      #expect(try CBORDeserializer().deserialize(Person.self, from: data) == ann)
    }

    @Test func structSerializesToTheExpectedMap() throws {
      let data = try CBORSerializer().serializeToData(ann)
      #expect(try CBORValue(decoding: data) == annValue)
    }

    @Test func builtValueDeserializesToTheStruct() throws {
      let data = annValue.encoded
      #expect(try CBORDeserializer().deserialize(Person.self, from: data) == ann)
    }

    @Test func unknownFieldsAreSkipped() throws {
      var value = annValue
      var map = try #require(value.mapValue)
      try map.append("extra", [1, [2]])
      value = .map(map)
      #expect(try CBORDeserializer().deserialize(Person.self, from: value.encoded) == ann)
    }

    /// A skipped map reserves room for its keys from the budget that the arrays and maps after it reserve from too.
    @Test func containersAfterASkippedMapDecodeTheSame() throws {
      var map = try CBORMap([("extra", .map(try CBORMap((0..<100).map { (.array([CBORValue($0)]), .array([CBORValue($0)])) })))])
      for entry in try #require(annValue.mapValue) { try map.append(entry.key, entry.value) }
      #expect(try CBORDeserializer().deserialize(Person.self, from: CBORValue.map(map).encoded) == ann)
    }

    @Test func enumCasesAreOneEntryMaps() throws {
      let dark = try CBORSerializer().serializeToData(Shade.dark)
      #expect(try CBORValue(decoding: dark) == ["dark": [:]])
      let rgb = try CBORSerializer().serializeToData(Shade.rgb(r: 9, g: 8, b: 7))
      #expect(try CBORValue(decoding: rgb) == ["rgb": ["r": 9, "g": 8, "b": 7]])
      #expect(try CBORDeserializer().deserialize(Shade.self, from: rgb) == .rgb(r: 9, g: 8, b: 7))
    }

    @Test func optionalIsNullWhenAbsent() throws {
      let none = try CBORSerializer().serializeToData(nil as Int?)
      #expect(Array(none) == [0xF6])
      #expect(try CBORDeserializer().deserialize(Int?.self, from: none) == nil)
      let some = try CBORSerializer().serializeToData(7 as Int?)
      #expect(try CBORDeserializer().deserialize(Int?.self, from: some) == 7)
    }

    @Test func integersUseTheShortestHead() throws {
      let cases: [(any CommonSerializable, [UInt8])] = [
        (0 as Int, [0x00]),
        (23 as UInt8, [0x17]),
        (24 as Int32, [0x18, 0x18]),
        (256 as UInt16, [0x19, 0x01, 0x00]),
        (65536 as Int, [0x1A, 0, 1, 0, 0]),
        (UInt64(1) << 32, [0x1B, 0, 0, 0, 1, 0, 0, 0, 0]),
        (-1 as Int8, [0x20]),
        (-25 as Int64, [0x38, 0x18]),
        (Int64.min, [0x3B, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]),
      ]
      for (value, expected) in cases {
        #expect(Array(try encode(value)) == expected)
      }
    }

    @Test func floatsKeepTheirWidth() throws {
      #expect(Array(try CBORSerializer().serializeToData(1.5 as Double)) == [0xFB, 0x3F, 0xF8, 0, 0, 0, 0, 0, 0])
      #expect(Array(try CBORSerializer().serializeToData(1.5 as Float)) == [0xFA, 0x3F, 0xC0, 0, 0])
      #expect(Array(try CBORSerializer().serializeToData(1.5 as Float16)) == [0xF9, 0x3E, 0x00])
      #expect(try CBORDeserializer().deserialize(Float16.self, from: Data([0xF9, 0x3E, 0x00])) == 1.5)
    }

    @Test func integersBecomeFloatsWithOneRounding() throws {
      let minus2p53minus2: [UInt8] = [0x3B, 0x00, 0x20, 0, 0, 0, 0, 0, 0x01]
      #expect(try CBORDeserializer().deserialize(Double.self, from: Data(minus2p53minus2)) == -9_007_199_254_740_994)
      let twoP60: UInt64 = 0x1000_0010_0000_0001
      let bytes: [UInt8] = [0x1B] + withUnsafeBytes(of: twoP60.bigEndian, Array.init)
      #expect(try CBORDeserializer().deserialize(Float.self, from: Data(bytes)) == Float(twoP60))
    }

    @Test func wideIntegersBecomeBignums() throws {
      let big = UInt128(UInt64.max) + 1
      let data = try CBORSerializer().serializeToData(big)
      #expect(Array(data) == [0xC2, 0x49, 1, 0, 0, 0, 0, 0, 0, 0, 0])
      #expect(try CBORDeserializer().deserialize(UInt128.self, from: data) == big)
      let low = Int128.min
      #expect(try CBORDeserializer().deserialize(Int128.self, from: try CBORSerializer().serializeToData(low)) == low)
      #expect(try CBORDeserializer().deserialize(Int128.self, from: Data([0x20])) == -1)
      #expect(Array(try CBORSerializer().serializeToData(UInt128(5))) == [0x05])
      // 2(h'05'), 2(h'0005'), 2(h'') and 3(h''): leading zeros and the empty string are read.
      for (bytes, value) in [([0xC2, 0x41, 0x05], 5), ([0xC2, 0x42, 0x00, 0x05], 5), ([0xC2, 0x40], 0), ([0xC3, 0x40], -1)] as [([UInt8], Int128)] {
        #expect(try CBORDeserializer().deserialize(Int128.self, from: Data(bytes)) == value)
      }
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Int.self, from: Data([0xC2, 0x41, 0x05])) }
    }

    @Test func dictionariesKeepNativeKeys() throws {
      let dictionary = [1: "a", -2: "b"]
      let data = try CBORSerializer().serializeToData(dictionary)
      let value = try CBORValue(decoding: data)
      #expect(value.mapValue?[1] == "a")
      #expect(value.mapValue?[.negative(1)] == "b")
      #expect(try CBORDeserializer().deserialize([Int: String].self, from: data) == dictionary)
    }

    @Test func emptyContainersAndUnwrittenSlots() throws {
      #expect(Array(try CBORSerializer().serializeToData([Int]())) == [0x80])
      #expect(Array(try CBORSerializer().serializeToData([String: Int]())) == [0xA0])
    }

    @Test func cborValueRoundTripsThroughTheGenericPath() throws {
      let value: CBORValue = ["a": [1, .negative(0), "x", .bytes(Data([1])), .null, true], 7: .double(2.5)]
      let data = try CBORSerializer().serializeToData(value)
      #expect(try CBORValue(decoding: data) == value)
      #expect(try CBORDeserializer().deserialize(CBORValue.self, from: data) == value)
      let viaGeneric = try CBORDeserializer().deserialize(Wrapper.self, from: (["inner": value] as CBORValue).encoded)
      #expect(viaGeneric.inner == value)
      for wide in [CBORValue.negative(UInt64(Int64.max) + 1), .negative(UInt64.max)] {
        let wrapped = try CBORDeserializer().deserialize(Wrapper.self, from: (["inner": wide] as CBORValue).encoded)
        #expect(wrapped.inner == wide)
      }
    }

    @Test func tagsPassOnlyThroughTheCBORValueOverloads() throws {
      let tagged = CBORValue.tagged(1, 1_700_000_000)
      #expect(throws: SerializationError.self) { try CBORSerializer().serializeToData(tagged) }
      let bytes = try CBORSerializer().serialize(tagged)
      #expect(try CBORDeserializer().deserialize(CBORValue.self, from: bytes.bytes.withUnsafeBytes { Data($0) }) == tagged)
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Int.self, from: tagged.encoded) }
    }

    @Test func cborValueKeepsEveryItemFromASpanToo() throws {
      for value: CBORValue in [.undefined, .tagged(1, 1_700_000_000), .simple(CBORSimpleValue(rawValue: 16)!)] {
        let read = try value.encoded.withUnsafeBytes { try CBORDeserializer().deserialize(CBORValue.self, from: RawSpan(_unsafeBytes: $0)) }
        #expect(read == value)
      }
      #expect(throws: DeserializationError.self) {
        try Data([0x01, 0x00]).withUnsafeBytes { try CBORDeserializer().deserialize(CBORValue.self, from: RawSpan(_unsafeBytes: $0)) }
      }
    }

    @Test func aBignumHoldingTheWrongTypeSaysWhatItHolds() {
      do {
        _ = try CBORDeserializer().deserialize(UInt128.self, from: Data([0xC2, 0x01]))
        Issue.record("expected a failure")
      } catch {
        #expect("\(error)".contains("integer"))
        #expect(!"\(error)".contains("end of data"))
      }
    }

    @Test func malformedInputIsRejected() {
      let truncated = annValue.encoded.dropLast()
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Person.self, from: Data(truncated)) }
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Int.self, from: Data()) }
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Int.self, from: Data([0x01, 0x02])) }
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Int.self, from: Data([0x1C])) }
    }

    @Test func duplicateKeysAreRejected() {
      let data = Data([0xA2, 0x61, 0x61, 0x01, 0x61, 0x61, 0x02])
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(CBORValue.self, from: data) }
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize([String: Int].self, from: data) }
    }

    @Test func invalidUTF8IsRejected() {
      let data = Data([0x62, 0xC3, 0x28])
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(String.self, from: data) }
      let key = Data([0xA1, 0x61, 0xFF, 0x01])
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize([String: Int].self, from: key) }
    }

    @Test func indefiniteLengthFollowsTheOptions() throws {
      let data = Data([0x9F, 0x01, 0x02, 0xFF])
      #expect(try CBORDeserializer().deserialize([Int].self, from: data) == [1, 2])
      let strict = CBORDeserializer(options: CBORDecodingOptions(allowsIndefiniteLength: false))
      #expect(throws: DeserializationError.self) { try strict.deserialize([Int].self, from: data) }
    }

    @Test func wrongTypesAndRangesCarryThePath() throws {
      var map = annValue.mapValue!
      map = try CBORMap(map.entries.map { $0.key == "age" ? ($0.key, CBORValue.unsigned(200)) : ($0.key, $0.value) })
      let data = CBORValue.map(map).encoded
      do {
        _ = try CBORDeserializer().deserialize(Person.self, from: data)
        Issue.record("expected a failure")
      } catch {
        #expect(error.structurePath?.description == "age")
      }
      let nested: CBORValue = ["address": ["city": "x", "zip": "oops"]]
      do {
        _ = try CBORDeserializer().deserialize(Wrapper2.self, from: nested.encoded)
        Issue.record("expected a failure")
      } catch {
        #expect(error.structurePath?.description == "address.zip")
      }
    }

    @Test func decoderErrorsAndUnusualKeysCarryThePath() throws {
      func path(_ type: (some CommonDeserializable).Type, _ bytes: [UInt8]) -> String? {
        do {
          _ = try CBORDeserializer().deserialize(type, from: Data(bytes))
          Issue.record("expected a failure")
          return nil
        } catch {
          return error.structurePath?.description
        }
      }
      let address: [UInt8] = [0x67] + Array("address".utf8)
      let badCity = address + [0xA2, 0x64] + Array("city".utf8) + [0x62, 0xC3, 0x28, 0x63] + Array("zip".utf8) + [0x01]
      #expect(path(Wrapper2.self, [0xA1] + badCity) == "address.city")
      let chunkedKeys = address + [0xA2, 0x7F, 0x64] + Array("city".utf8) + [0xFF, 0x61, 0x78, 0x7F, 0x63] + Array("zip".utf8) + [0xFF, 0x64] + Array("oops".utf8)
      #expect(path(Wrapper2.self, [0xA1] + chunkedKeys) == "address.zip")
      #expect(path([String: Int].self, [0xA1, 0x7F, 0x61, 0x61, 0xFF, 0x61, 0x78]) == "a")
      #expect(path([Int: Int].self, [0xA1, 0x20, 0x61, 0x78]) == StructurePath([.integerKey(-1)]).description)
    }

    @Test func pathsNameTheItemThatFailed() throws {
      func path(_ type: (some CommonDeserializable).Type, _ bytes: [UInt8], _ options: CBORDecodingOptions = CBORDecodingOptions()) -> String? {
        do {
          _ = try CBORDeserializer(options: options).deserialize(type, from: Data(bytes))
          Issue.record("expected a failure")
          return nil
        } catch {
          return error.structurePath?.description
        }
      }
      let chunkedAddress: [UInt8] = [0xA1, 0x7F, 0x67] + Array("address".utf8) + [0xFF, 0xA1, 0x64] + Array("city".utf8) + [0x61, 0x78]
      #expect(path(Wrapper2.self, chunkedAddress, CBORDecodingOptions(maxDepth: 2)) == "address")
      let badB: [UInt8] = [0x61, 0x62, 0x62, 0xC3, 0x28]
      #expect(path(FirstEntry.self, [0xA2, 0x61, 0x61, 0x01] + badB) == "b")
      #expect(path(FirstElement.self, [0x82, 0x01, 0x62, 0xC3, 0x28]) == StructurePath([.index(1)]).description)
      #expect(path([String: Int].self, [0xA2, 0x61, 0x61, 0x01, 0x61, 0xFF, 0x02]) != "a")
      #expect(path(ExpectsSecond.self, [0xA2, 0x61, 0x61, 0x01, 0x61, 0xFF, 0x02]) == StructurePath([]).description)
    }

    @Test func aValueWrittenAfterItsKeySerializerSeesTheKey() {
      do {
        _ = try CBORSerializer().serialize(TwoStepEntry())
        Issue.record("expected a failure")
      } catch {
        #expect(error.structurePath?.description == "a")
      }
    }

    @Test func definiteTextIsLentFromTheInput() throws {
      #expect(try CBORDeserializer().deserialize(LentText.self, from: Data([0x62, 0x61, 0x62])).borrowed)
      #expect(try !CBORDeserializer().deserialize(LentText.self, from: Data([0x7F, 0x61, 0x61, 0xFF])).borrowed)
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(LentText.self, from: Data([0x62, 0xC3, 0x28])) }
    }

    @Test func emptyInputIsRefusedByEveryEntryPoint() {
      let empty = Data()
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Int.self, from: empty) }
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(CBORValue.self, from: empty) }
      #expect(throws: DeserializationError.self) {
        try empty.withUnsafeBytes { try CBORDeserializer().deserialize(Int.self, from: RawSpan(_unsafeBytes: $0)) }
      }
      #expect(throws: DeserializationError.self) {
        try empty.withUnsafeBytes { try CBORDeserializer().deserialize(CBORValue.self, from: RawSpan(_unsafeBytes: $0)) }
      }
    }

    @Test func theTopLevelItemIsCheckedEvenWhenNothingReadsIt() throws {
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Ignores.self, from: Data()) }
      #expect(throws: DeserializationError.self) {
        try Data().withUnsafeBytes { try CBORDeserializer().deserialize(Ignores.self, from: RawSpan(_unsafeBytes: $0)) }
      }
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Ignores.self, from: Data([0x62, 0xC3, 0x28])) }
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Ignores.self, from: Data([0x01, 0x02])) }
      _ = try CBORDeserializer().deserialize(Ignores.self, from: Data([0x82, 0x01, 0x02]))
    }

    @Test func aValueWithNoCounterpartNamesItsPath() {
      do {
        _ = try CBORSerializer().serialize(Wrapper(inner: .tagged(1, 0)))
        Issue.record("expected a failure")
      } catch {
        #expect(error.structurePath?.description == "inner")
      }
    }

    @Test func bytesWrittenInPiecesKeepToTheirCount() throws {
      func write(_ declared: Int?, _ pieces: [[UInt8]]) throws -> [UInt8] {
        Array(try CBORSerializer().serializeToData(Pieces(declared: declared, pieces: pieces)))
      }
      #expect(try write(3, [[1], [2, 3]]) == [0x43, 1, 2, 3])
      #expect(try write(nil, [[1], [2, 3]]) == [0x43, 1, 2, 3])
      #expect(try write(0, []) == [0x40])
      #expect(try write(nil, []) == [0x40])
      let long = [UInt8](repeating: 7, count: 24)
      #expect(try write(nil, [Array(long[..<10]), Array(long[10...])]) == [0x58, 24] + long)
      #expect(throws: SerializationError.self) { try write(2, [[1], [2, 3]]) }
      #expect(throws: SerializationError.self) { try write(4, [[1], [2, 3]]) }
    }

    @Test func definiteBytesAreLentFromTheInput() throws {
      #expect(try CBORDeserializer().deserialize(Lent.self, from: Data([0x42, 0x01, 0x02])).borrowed)
      #expect(try !CBORDeserializer().deserialize(Lent.self, from: Data([0x5F, 0x41, 0x01, 0xFF])).borrowed)
    }

    @Test func float16RoundsDoublesOnce() throws {
      let justAboveHalfAnUlp: [UInt8] = [0xFB, 0x3F, 0xF0, 0x02, 0, 0, 0, 0, 0x01]
      #expect(try CBORDeserializer().deserialize(Float16.self, from: Data(justAboveHalfAnUlp)) == 1.0009765625)
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Float16.self, from: Data([0xFA, 0x47, 0x80, 0, 0])) }
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Float16.self, from: Data([0xFA, 0x33, 0x00, 0, 0])) }
    }

    @Test func doublesThatUnderflowFloatAreRefused() throws {
      #expect(throws: DeserializationError.self) { try CBORDeserializer().deserialize(Float.self, from: Data([0xFB, 0, 0, 0, 0, 0, 0, 0, 0x01])) }
      let smallest = CBORValue.double(Double(Float.leastNonzeroMagnitude)).encoded
      #expect(try CBORDeserializer().deserialize(Float.self, from: smallest) == .leastNonzeroMagnitude)
      let minusZero = try CBORDeserializer().deserialize(Float.self, from: CBORValue.double(-0.0).encoded)
      #expect(minusZero == 0 && minusZero.sign == .minus)
    }

    @Test func serializedItemCountMismatchesAreErrors() {
      #expect(throws: SerializationError.self) {
        _ = try CBORSerializer().serialize(Short())
      }
      #expect(throws: SerializationError.self) {
        _ = try CBORSerializer().serialize(KeyWithoutValue())
      }
    }

    @Test func rootThatWritesNothingIsAnEmptyMap() throws {
      #expect(Array(try CBORSerializer().serializeToData(Empty())) == [0xA0])
    }

    /// Compiles only while both are `Sendable`.
    @Test func serializerAndDeserializerAreSendable() {
      func send(_: some Sendable) {}
      send(CBORSerializer())
      send(CBORDeserializer())
    }

    private func encode(_ value: any CommonSerializable) throws -> Data {
      func go<T: CommonSerializable>(_ value: T) throws -> Data { try CBORSerializer().serializeToData(value) }
      return try go(value)
    }
  }

  @CommonSerializable
  @CommonDeserializable
  struct Wrapper {
    let inner: CBORValue
  }

  @CommonDeserializable
  struct Wrapper2 {
    let address: Address
  }

  struct Short: CommonSerializable {
    func serialize(to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable) throws(SerializationError) {
      var array = try serializer.beginArray(elementCount: 2)
      try array.serialize(1)
      try array.finish()
    }
  }

  struct KeyWithoutValue: CommonSerializable {
    func serialize(to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable) throws(SerializationError) {
      var map = try serializer.beginDictionary(pairCount: nil)
      try map.keySerializer().serialize("a")
      try map.finish()
    }
  }

  /// Reads the first entry of a map and leaves the rest to `finish()`.
  struct FirstEntry: CommonDeserializable {
    static func deserialize(from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable) throws(DeserializationError) -> FirstEntry {
      var fields = try deserializer.beginStruct()
      _ = try fields.nextKey()
      _ = try fields.nextValue().deserialize(Int.self)
      try fields.finish()
      return FirstEntry()
    }
  }

  /// Reads the first element of an array and leaves the rest to `finish()`.
  struct FirstElement: CommonDeserializable {
    static func deserialize(from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable) throws(DeserializationError) -> FirstElement {
      var elements = try deserializer.beginArray()
      _ = try elements.nextElement()?.deserialize(Int.self)
      try elements.finish()
      return FirstElement()
    }
  }

  struct Empty: CommonSerializable {
    func serialize(to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable) throws(SerializationError) {}
  }

  /// Reads the first entry of a map, then expects the next one in order.
  struct ExpectsSecond: CommonDeserializable {
    static func deserialize(from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable) throws(DeserializationError) -> ExpectsSecond {
      var fields = try deserializer.beginStruct()
      _ = try fields.nextKey()
      _ = try fields.nextValue().deserialize(Int.self)
      _ = try fields.expectField(required: true) { _ in true }?.deserialize(Int.self)
      try fields.finish()
      return ExpectsSecond()
    }
  }

  struct Refuse: CommonSerializable {
    func serialize(to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable) throws(SerializationError) {
      throw .custom("refused", at: serializer.structurePath)
    }
  }

  struct TwoStepEntry: CommonSerializable {
    func serialize(to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable) throws(SerializationError) {
      var map = try serializer.beginDictionary(pairCount: 1)
      try map.keySerializer().serialize("a")
      try Refuse().serialize(to: map.valueSerializer())
      try map.finish()
    }
  }

  /// Reads nothing from the deserializer.
  struct Ignores: CommonDeserializable {
    static func deserialize(from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable) throws(DeserializationError) -> Ignores {
      Ignores()
    }
  }

  /// A byte string written in pieces, the first byte on its own and the rest as spans.
  struct Pieces: CommonSerializable {
    let declared: Int?
    let pieces: [[UInt8]]

    func serialize(to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable) throws(SerializationError) {
      var bytes = try serializer.beginBytes(byteCount: declared)
      for (index, piece) in pieces.enumerated() {
        if index == 0 && piece.count == 1 {
          try bytes.serialize(piece[0])
        } else {
          try bytes.serialize(piece.span.bytes)
        }
      }
      try bytes.finish()
    }
  }

  /// Whether the deserializer lent the text from its input.
  struct LentText: CommonDeserializable {
    let borrowed: Bool

    private struct Visitor: DeserializationStringVisitor {
      typealias DeserializedValue = Bool

      func visitUTF8Bytes(_ buffer: UTF8Span) throws(DeserializationError) -> Bool { false }
      func visitBorrowedUTF8Bytes(_ span: UTF8Span) throws(DeserializationError) -> Bool { true }
      func visitString(_ string: String) throws(DeserializationError) -> Bool { false }
    }

    static func deserialize(from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable) throws(DeserializationError) -> LentText {
      LentText(borrowed: try deserializer.deserializeString(Visitor()))
    }
  }

  /// Whether the deserializer lent the bytes from its input.
  struct Lent: CommonDeserializable {
    let borrowed: Bool

    private struct Visitor: DeserializationBytesVisitor {
      typealias DeserializedValue = Bool

      func visitBytes(_ span: RawSpan) throws(DeserializationError) -> Bool { false }
      func visitBorrowedBytes(_ span: RawSpan) throws(DeserializationError) -> Bool { true }
    }

    static func deserialize(from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable) throws(DeserializationError) -> Lent {
      Lent(borrowed: try deserializer.deserializeBytes(Visitor()))
    }
  }
#endif
