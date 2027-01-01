#if Serialization && canImport(Serialization)
  import CBOR
  import Serialization

  #if canImport(FoundationEssentials)
    import FoundationEssentials
  #else
    import Foundation
  #endif

  /// Writes values as CBOR, in the shape of `JSONSerializer`.
  public struct CBORSerializer: Sendable {
    public init() {}

    @inlinable
    public func serialize(_ value: borrowing some CommonSerializable & ~Copyable) throws(SerializationError) -> GrowableSerializationBytes {
      let output = CBOROutput()
      try value.serialize(to: CBORDirectSerializer(output: output))
      return output.takeBytes()
    }

    /// Writes `value` with every tag, simple value and raw item kept, which the generic path cannot.
    ///
    /// - Parameter value: The value to write.
    /// - Returns: The encoding of `value`.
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
  public struct CBORDeserializer: Sendable {
    public var options: CBORDecodingOptions

    public init(options: CBORDecodingOptions = CBORDecodingOptions()) {
      self.options = options
    }

    public func deserialize<T: CommonDeserializable>(_ type: T.Type, from data: Data) throws(DeserializationError) -> T {
      var result: Result<T, DeserializationError>?
      data.withUnsafeBytes { result = read(type, $0) }
      return try result!.get()
    }

    public func deserialize<T: CommonDeserializable>(_ type: T.Type, from bytes: RawSpan) throws(DeserializationError) -> T {
      try bytes.withUnsafeBytes { (buffer) throws(DeserializationError) in try read(type, buffer).get() }
    }

    private func read<T: CommonDeserializable>(_ type: T.Type, _ buffer: UnsafeRawBufferPointer) -> Result<T, DeserializationError> {
      var reader = CBORReader(buffer: buffer, options: options)
      return withUnsafeMutablePointer(to: &reader) { pointer in
        Result { () throws(DeserializationError) in
          let value = try CBORStreamDeserializer(reader: pointer).deserialize(type)
          if pointer.pointee.decoder.offset == 0 {
            do throws(CBORError) {
              try pointer.pointee.skip()
            } catch {
              throw DeserializationError(error, at: pointer.pointee.path)
            }
          }
          let offset = pointer.pointee.decoder.offset
          guard offset == buffer.count else { throw DeserializationError(.trailingBytes) }
          return value
        }
      }
    }

    /// Reads `data` as the item it is, tags and simple values included.
    ///
    /// - Parameters:
    ///   - type: The type to read, `CBORValue`.
    ///   - data: The bytes to read.
    /// - Returns: The decoded item.
    /// - Throws: A `DeserializationError` made from the `CBORError` that decoding `data` throws.
    public func deserialize(_ type: CBORValue.Type, from data: Data) throws(DeserializationError) -> CBORValue {
      do throws(CBORError) {
        return try CBORValue(decoding: data, options: options)
      } catch {
        throw DeserializationError(error)
      }
    }

    /// Reads `bytes` as the item they are, tags and simple values included.
    ///
    /// - Parameters:
    ///   - type: The type to read, `CBORValue`.
    ///   - bytes: The bytes to read.
    /// - Returns: The decoded item.
    /// - Throws: A `DeserializationError` made from the `CBORError` that decoding `bytes` throws.
    public func deserialize(_ type: CBORValue.Type, from bytes: RawSpan) throws(DeserializationError) -> CBORValue {
      try bytes.withUnsafeBytes { (buffer) throws(DeserializationError) in
        do throws(CBORError) {
          return try CBORValue(decoding: buffer, options: options)
        } catch {
          throw DeserializationError(error)
        }
      }
    }
  }
#endif
