#if Serialization && canImport(Serialization)
  import CBOR
  import Serialization

  #if canImport(FoundationEssentials)
    import FoundationEssentials
  #else
    import Foundation
  #endif

  /// Writes values as CBOR, in the shape of `JSONSerializer`.
  public struct CBORSerializer {
    public init() {}

    @inlinable
    public func serialize(_ value: borrowing some CommonSerializable & ~Copyable) throws(SerializationError) -> GrowableSerializationBytes {
      let output = CBOROutput()
      try value.serialize(to: CBORDirectSerializer(output: output))
      return output.takeBytes()
    }

    /// Writes `value` with every tag, simple value and raw item kept, which the generic path cannot.
    public func serialize(_ value: CBORValue) throws(SerializationError) -> GrowableSerializationBytes {
      var bytes = GrowableSerializationBytes()
      let encoded = value.encoded
      encoded.withUnsafeBytes { bytes.append(RawSpan(_unsafeBytes: $0)) }
      return bytes
    }

    @inlinable
    public func serialize<T: ~Copyable>(_ value: borrowing some CommonSerializable & ~Copyable, _ resultSpanClosure: (RawSpan) throws(SerializationError) -> T) throws(SerializationError) -> T {
      let bytes: GrowableSerializationBytes = try serialize(value)
      return try resultSpanClosure(bytes.bytes)
    }

    @inlinable
    public func serializeToData(_ value: borrowing some CommonSerializable & ~Copyable) throws(SerializationError) -> Data {
      let bytes: GrowableSerializationBytes = try serialize(value)
      return Data(bytes.bytes)
    }
  }

  extension Data {
    @usableFromInline
    init(_ span: RawSpan) {
      self = span.withUnsafeBytes { Data($0) }
    }
  }

  /// Reads CBOR into values, in the shape of `JSONDeserializer`.
  public struct CBORDeserializer {
    public var options: CBORDecodingOptions

    public init(options: CBORDecodingOptions = CBORDecodingOptions()) {
      self.options = options
    }

    public func deserialize<T: CommonDeserializable>(_ type: T.Type, from data: Data) throws(DeserializationError) -> T {
      let value: CBORValue
      do throws(CBORError) {
        value = try CBORValue(decoding: data, options: options)
      } catch {
        throw DeserializationError(error)
      }
      return try CBORValueDeserializer(value: value, state: CBORDeserializationState()).deserialize(type)
    }

    public func deserialize<T: CommonDeserializable>(_ type: T.Type, from bytes: RawSpan) throws(DeserializationError) -> T {
      try deserialize(type, from: Data(bytes))
    }

    /// Reads `data` as the item it is, tags and simple values included.
    public func deserialize(_ type: CBORValue.Type, from data: Data) throws(DeserializationError) -> CBORValue {
      do throws(CBORError) {
        return try CBORValue(decoding: data, options: options)
      } catch {
        throw DeserializationError(error)
      }
    }
  }
#endif
