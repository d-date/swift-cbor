#if Serialization && canImport(Serialization)
  import CBOR
  import Foundation
  import Serialization
  import SerializationCBOR
  import Testing

  /// The reader walks the input where it lies, so these feed it what `CBORValue(decoding:options:)` accepts
  /// and refuses and expect the same verdict.
  @Suite struct CBORStreamingStrictnessTests {
    private func throughReader<T: CommonDeserializable>(_ type: T.Type, _ data: [UInt8], _ options: CBORDecodingOptions = CBORDecodingOptions()) throws -> T {
      try CBORDeserializer(options: options).deserialize(type, from: Data(data))
    }

    private func throughReader<T: CommonDeserializable>(_ type: T.Type, span data: [UInt8]) throws -> T {
      try data.withUnsafeBytes { try CBORDeserializer().deserialize(type, from: RawSpan(_unsafeBytes: $0)) }
    }

    private static let addressHead: [UInt8] = [0xA3, 0x64, 0x63, 0x69, 0x74, 0x79, 0x61, 0x78, 0x63, 0x7A, 0x69, 0x70, 0x01, 0x65, 0x65, 0x78, 0x74, 0x72, 0x61]
    private static let tooDeep = [UInt8](repeating: 0x81, count: 64) + [0x01]
    private static let deepest = [UInt8](repeating: 0x81, count: 63) + [0x01]

    private static let invalid: [(String, [UInt8])] = [
      ("truncated array", [0x82, 0x01]),
      ("trailing byte", [0x01, 0x00]),
      ("reserved additional information", [0x1C]),
      ("indefinite integer", [0x1F]),
      ("stray break", [0xFF]),
      ("break in a definite array", [0x81, 0xFF]),
      ("chunk of the wrong type", [0x7F, 0x41, 0x61, 0xFF]),
      ("missing break", [0x9F, 0x01]),
      ("missing break in a map", [0xBF, 0x01, 0x02]),
      ("odd indefinite map", [0xBF, 0x01, 0xFF]),
      ("invalid UTF-8", [0x62, 0xC3, 0x28]),
      ("overlong UTF-8", [0x62, 0xC0, 0x80]),
      ("surrogate", [0x63, 0xED, 0xA0, 0x80]),
      ("code point split across chunks", [0x7F, 0x61, 0xC3, 0x61, 0xA9, 0xFF]),
      ("invalid UTF-8 key", [0xA1, 0x61, 0xFF, 0x01]),
      ("duplicate text key", [0xA2, 0x61, 0x61, 0x01, 0x61, 0x61, 0x02]),
      ("duplicate integer key in two heads", [0xA2, 0x01, 0x01, 0x18, 0x01, 0x02]),
      ("duplicate numeric key in two widths", [0xA2, 0xF9, 0x3C, 0x00, 0x01, 0xFB, 0x3F, 0xF0, 0, 0, 0, 0, 0, 0, 0x02]),
      ("duplicate key in two spellings", [0xA2, 0x61, 0x61, 0x01, 0x7F, 0x61, 0x61, 0xFF, 0x02]),
      ("duplicate key in two spellings, indefinite first", [0xA2, 0x7F, 0x61, 0x61, 0xFF, 0x01, 0x61, 0x61, 0x02]),
      ("duplicate array key", [0xA2, 0x81, 0x01, 0x01, 0x81, 0x01, 0x02]),
      ("duplicate key after another map", [0xA3, 0x61, 0x61, 0xA1, 0x61, 0x62, 0x01, 0x02, 0x61, 0x61, 0x03]),
      ("nested duplicate key", [0x81, 0xA2, 0x61, 0x61, 0x01, 0x61, 0x61, 0x02]),
      ("too deep", tooDeep),
      ("too deep in a tag", [UInt8](repeating: 0xC1, count: 64) + [0x01]),
      ("too deep in arrays that count every byte left", (0..<64).flatMap { _ in [0x99, 0x40, 0x00] } + [UInt8](repeating: 0, count: 16_384)),
      ("too deep in maps that count every byte left", (0..<64).flatMap { _ in [0xB9, 0x40, 0x00, 0x00] } + [UInt8](repeating: 0, count: 32_768)),
      ("length past the end", [0x5B, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]),
      ("array count past the end", [0x9A, 0xFF, 0xFF, 0xFF, 0xFF]),
      ("simple value in the one-byte form", [0xF8, 0x10]),
      ("empty", []),
    ]

    private static let valid: [(String, [UInt8])] = [
      ("integers in long heads", [0x83, 0x18, 0x01, 0x19, 0, 2, 0x3A, 0, 0, 0, 2]),
      ("half and single floats", [0x82, 0xF9, 0x3C, 0x00, 0xFA, 0x3F, 0xC0, 0, 0]),
      ("indefinite array and map", [0x9F, 0xBF, 0x61, 0x61, 0x01, 0xFF, 0x80, 0xFF]),
      ("indefinite strings", [0x82, 0x7F, 0x61, 0x61, 0x62, 0x62, 0x63, 0xFF, 0x5F, 0x41, 1, 0x42, 2, 3, 0xFF]),
      ("distinct keys of different types", [0xA3, 0x61, 0x31, 0x01, 0x01, 0x02, 0xF5, 0x03]),
      ("key shared by two maps", [0x82, 0xA1, 0x61, 0x61, 0x01, 0xA1, 0x61, 0x61, 0x02]),
      ("key of an outer map reused inside", [0xA2, 0x61, 0x61, 0xA1, 0x61, 0x61, 0x01, 0x61, 0x62, 0x02]),
      ("empty containers", [0x84, 0x80, 0xA0, 0x40, 0x60]),
      ("deepest nesting", deepest),
      ("indefinite text key", [0xA1, 0x7F, 0x61, 0x61, 0xFF, 0x01]),
    ]

    @Test func bothRefuseWhatIsInvalid() {
      for (name, bytes) in Self.invalid {
        #expect(throws: CBORError.self, "decoder: \(name)") { try CBORValue(decoding: Data(bytes)) }
        #expect(throws: DeserializationError.self, "reader: \(name)") { try throughReader(CBORValue.self, bytes) }
        #expect(throws: DeserializationError.self, "reader on a span: \(name)") { try throughReader(CBORValue.self, span: bytes) }
      }
    }

    @Test func bothReadWhatIsValid() throws {
      for (name, bytes) in Self.valid {
        let expected = try CBORValue(decoding: Data(bytes))
        #expect(try throughReader(CBORValue.self, bytes) == expected, "reader: \(name)")
        #expect(try throughReader(CBORValue.self, span: bytes) == expected, "reader on a span: \(name)")
      }
    }

    /// A map of text keys, `a` and `b` among them past the point where the reader indexes the keys.
    private static func map(keys: [String]) -> [UInt8] {
      var bytes: [UInt8] = [0xB8, UInt8(keys.count)]
      for (index, key) in keys.enumerated() {
        bytes += [UInt8(0x60 + key.utf8.count)] + Array(key.utf8) + [UInt8(index % 20)]
      }
      return bytes
    }

    @Test func largeMapsAreCheckedForDuplicateKeys() throws {
      let keys = (0..<40).map { "key\($0)" }
      let fine = Self.map(keys: keys)
      #expect(try throughReader([String: Int].self, fine).count == 40)
      #expect(try throughReader(CBORValue.self, fine) == CBORValue(decoding: Data(fine)))
      for duplicate in [0, 16, 17, 33, 38] {
        let bytes = Self.map(keys: Array(keys.dropLast()) + [keys[duplicate]])
        #expect(throws: CBORError.self) { try CBORValue(decoding: Data(bytes)) }
        #expect(throws: DeserializationError.self) { try throughReader([String: Int].self, bytes) }
        #expect(throws: DeserializationError.self) { try throughReader(CBORValue.self, bytes) }
      }
    }

    @Test func indefiniteLengthIsRefusedByBothWhenTheOptionsSayNo() {
      let strict = CBORDecodingOptions(allowsIndefiniteLength: false)
      for bytes: [UInt8] in [[0x9F, 0xFF], [0xBF, 0xFF], [0x5F, 0xFF], [0x7F, 0xFF], [0x81, 0x9F, 0xFF], [0xA1, 0x7F, 0xFF, 0x01]] {
        #expect(throws: CBORError.self) { try CBORValue(decoding: Data(bytes), options: strict) }
        #expect(throws: DeserializationError.self) { try throughReader(CBORValue.self, bytes, strict) }
      }
      // A struct that does not read the field must refuse it as well.
      #expect(throws: DeserializationError.self) {
        try throughReader(Address.self, Self.addressHead + [0x9F, 0xFF], strict)
      }
    }

    @Test func depthLimitIsTheOptions() throws {
      let shallow = CBORDecodingOptions(maxDepth: 3)
      for bytes: [UInt8] in [[0x81, 0x81, 0x81, 0x01], [0xA1, 0x01, 0xA1, 0x01, 0xA1, 0x01, 0x01]] {
        #expect(throws: CBORError.self) { try CBORValue(decoding: Data(bytes), options: shallow) }
        #expect(throws: DeserializationError.self) { try throughReader(CBORValue.self, bytes, shallow) }
      }
      let fits: [UInt8] = [0x81, 0x81, 0x01]
      #expect(try throughReader(CBORValue.self, fits, shallow) == CBORValue(decoding: Data(fits), options: shallow))
    }

    @Test func fieldsATypeDoesNotReadAreStillChecked() throws {
      let head = Self.addressHead
      let good = head + [0x80]
      #expect(try throughReader(Address.self, good) == Address(city: "x", zip: 1))
      let bad: [[UInt8]] = [
        [0xA2, 0x61, 0x61, 0x01, 0x61, 0x61, 0x02],
        [0x62, 0xC3, 0x28],
        Self.tooDeep,
        [0x9F, 0x01],
        [0x1C],
        [0x82, 0x01],
      ]
      for extra in bad {
        #expect(throws: DeserializationError.self) { try throughReader(Address.self, head + extra) }
      }
      #expect(throws: DeserializationError.self) { try throughReader(Address.self, good + [0x00]) }
      #expect(throws: DeserializationError.self) { try throughReader(Address.self, [UInt8](good.dropLast())) }
    }

    @Test func valuesATypeNeverAsksForAreStillSkippedAndChecked() throws {
      let maps: [UInt8] = [0x82, 0xA2, 0x61, 0x61, 0x01, 0x61, 0x62, 0x02, 0xBF, 0x61, 0x63, 0x03, 0xFF]
      #expect(try throughReader([KeysOnly].self, maps).map(\.keys) == [["a", "b"], ["c"]])
      for bytes: [UInt8] in [[0xBF, 0x61, 0x61, 0xFF], [0xA1, 0x61, 0x61], [0xA1, 0x61, 0x61, 0x1C]] {
        #expect(throws: CBORError.self) { try CBORValue(decoding: Data(bytes)) }
        #expect(throws: DeserializationError.self) { try throughReader(KeysOnly.self, bytes) }
      }
    }

    @Test func undefinedOnlyPassesThroughTheCBORValueOverload() throws {
      #expect(try CBORDeserializer().deserialize(CBORValue.self, from: Data([0xF7])) == .undefined)
      #expect(throws: DeserializationError.self) { try throughReader(CBORValue.self, [0xF7]) }
      #expect(throws: DeserializationError.self) { try throughReader(CBORValue.self, [0x81, 0xF7]) }
    }

    @Test func everyMutationOfADocumentGetsTheSameVerdict() throws {
      let documents: [[UInt8]] = [
        Array(try CBORSerializer().serializeToData(Fixture.person)),
        [0xBF, 0x61, 0x61, 0x9F, 0x01, 0x02, 0xFF, 0x61, 0x62, 0x7F, 0x61, 0x78, 0xFF, 0xFF],
        [0xA3, 0x01, 0x01, 0x61, 0x61, 0xF9, 0x3C, 0x00, 0x82, 0x01, 0x02, 0x9F, 0xFF],
      ]
      let replacements: [UInt8] = [0x00, 0x01, 0x18, 0x1C, 0x1F, 0x41, 0x5F, 0x61, 0x7F, 0x80, 0x81, 0x9F, 0xA1, 0xBF, 0xC0, 0xC1, 0xF6, 0xF7, 0xFF]
      var cases = 0
      for document in documents {
        var inputs: [[UInt8]] = (0..<document.count).map { [UInt8](document.prefix($0)) }
        inputs.append(document + [0x00])
        for index in document.indices {
          for byte in replacements where byte != document[index] {
            var mutated = document
            mutated[index] = byte
            inputs.append(mutated)
          }
        }
        for input in inputs {
          cases += 1
          let core = try? CBORValue(decoding: Data(input))
          let reader = try? throughReader(CBORValue.self, input)
          let skipped = try? throughReader(KeysOnly.self, input)
          if core == nil {
            #expect(reader == nil, "decoder refuses \(input), reader accepts")
            #expect(skipped == nil, "decoder refuses \(input), skipping the values accepts")
          } else {
            if !Self.carriesTagsOrSimpleValues(core!) {
              #expect(reader != nil, "decoder accepts \(input), reader refuses")
            }
            if let map = core!.mapValue, map.allSatisfy({ $0.key.textValue != nil }) {
              #expect(skipped != nil, "decoder accepts \(input), skipping the values refuses")
            }
          }
        }
      }
      #expect(cases > 500)
    }

    private static func carriesTagsOrSimpleValues(_ value: CBORValue) -> Bool {
      switch value {
      case .tagged, .simple, .undefined, .raw: true
      case .array(let elements): elements.contains(where: carriesTagsOrSimpleValues)
      case .map(let map): map.contains { carriesTagsOrSimpleValues($0.key) || carriesTagsOrSimpleValues($0.value) }
      default: false
      }
    }
  }

  /// Reads every key of a map and never asks for a value.
  private struct KeysOnly: CommonDeserializable {
    let keys: [String]

    static func deserialize(from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable) throws(DeserializationError) -> KeysOnly {
      var fields = try deserializer.beginStruct()
      var keys: [String] = []
      while let key = try fields.nextKey() { keys.append(key) }
      try fields.finish()
      return KeysOnly(keys: keys)
    }
  }

  private enum Fixture {
    static let person = Address(city: "Tokyo", zip: 1000)
  }
#endif
