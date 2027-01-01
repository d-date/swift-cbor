#if Serialization && canImport(Serialization)
  import CBOR
  import Serialization

  #if canImport(FoundationEssentials)
    import FoundationEssentials
  #else
    import Foundation
  #endif

  /// Through a generic serializer, a `CBORValue` carries what the common data model has: tags, simple values, `undefined` and raw items throw.
  ///
  /// ``CBORSerializer/serialize(_:)-(CBORValue)``, ``CBORDeserializer/deserialize(_:from:)-(CBORValue.Type,Data)`` and ``CBORDeserializer/deserialize(_:from:)-(CBORValue.Type,RawSpan)`` keep them.
  extension CBORValue: CommonSerializable {
    public func serialize(to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable) throws(SerializationError) {
      switch self {
      case .unsigned(let value):
        try serializer.serialize(value)
      case .negative(let n):
        if n <= UInt64(Int64.max) {
          try serializer.serialize(-1 - Int64(n))
        } else {
          try serializer.serialize(-1 - Int128(n))
        }
      case .bytes(let data):
        let bytes = [UInt8](data)
        try serializer.serializeBytes(bytes.span.bytes)
      case .text(let text):
        try serializer.serialize(text)
      case .array(let elements):
        var array = try serializer.beginArray(elementCount: elements.count)
        for element in elements { try array.serialize(element) }
        try array.finish()
      case .map(let map):
        var dictionary = try serializer.beginDictionary(pairCount: map.count)
        for entry in map { try dictionary.serialize(key: entry.key, value: entry.value) }
        try dictionary.finish()
      case .bool(let value):
        try serializer.serialize(value)
      case .null:
        try serializer.serializeNil()
      case .float(let value):
        try serializer.serialize(value)
      case .double(let value):
        try serializer.serialize(value)
      case .tagged, .simple, .undefined, .raw:
        throw .unsupportedType("CBOR tag, simple value, undefined or raw item", at: serializer.structurePath)
      }
    }
  }

  private struct CBORValueVisitor: CommonDeserializationVisitor {
    typealias DeserializedValue = CBORValue

    func visit(_ bool: Bool) throws(DeserializationError) -> CBORValue { .bool(bool) }
    func visit(_ integer: Int64) throws(DeserializationError) -> CBORValue { CBORValue(integer) }
    func visit(_ integer: UInt64) throws(DeserializationError) -> CBORValue { .unsigned(integer) }
    func visit(_ integer: Int128) throws(DeserializationError) -> CBORValue { try wide(integer) }
    func visit(_ integer: UInt128) throws(DeserializationError) -> CBORValue { try wide(integer) }
    func visit(_ double: Double) throws(DeserializationError) -> CBORValue { .double(double) }
    func visit(_ float: Float) throws(DeserializationError) -> CBORValue { .float(float) }
    func visitNone() throws(DeserializationError) -> CBORValue { .null }
    func visitString(_ string: String) throws(DeserializationError) -> CBORValue { .text(string) }
    func visitUTF8Bytes(_ buffer: UTF8Span) throws(DeserializationError) -> CBORValue { .text(String(copying: buffer)) }
    func visitBytes(_ span: RawSpan) throws(DeserializationError) -> CBORValue { .bytes(Data(span)) }

    private func wide(_ integer: some BinaryInteger) throws(DeserializationError) -> CBORValue {
      guard integer >= -(Int128(1) << 64) && integer <= UInt64.max else {
        throw .unsupportedType("integer beyond 64 bits")
      }
      return CBORValue(integer)
    }

    func visit(deserializer: inout some CommonArrayDeserializer & ~Copyable & ~Escapable) throws(DeserializationError) -> CBORValue {
      var elements: [CBORValue] = []
      while let element = try deserializer.nextElement() {
        elements.append(try element.deserialize(CBORValue.self))
      }
      return .array(elements)
    }

    func visit(deserializer: inout some CommonDictionaryDeserializer & ~Copyable & ~Escapable) throws(DeserializationError) -> CBORValue {
      var map = CBORMap()
      while let key = try deserializer.nextKeyDeserializer() {
        let key = try key.deserialize(CBORValue.self)
        let value = try deserializer.nextValue().deserialize(CBORValue.self)
        do throws(CBORError) {
          try map.append(key, value)
        } catch {
          throw DeserializationError(error, at: deserializer.structurePath)
        }
      }
      return .map(map)
    }
  }

  extension CBORValue: CommonDeserializable {
    public static func deserialize(from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable) throws(DeserializationError) -> CBORValue {
      try deserializer.deserializeAny(CBORValueVisitor())
    }
  }
#endif
