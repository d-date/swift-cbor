#if Serialization && canImport(Serialization)
  import CBOR
  import Serialization

  #if canImport(FoundationEssentials)
    import FoundationEssentials
  #else
    import Foundation
  #endif

  /// The path of the value being read, shared by every deserializer of one document.
  @usableFromInline
  final class CBORDeserializationState {
    enum Frame {
      case index(Int)
      case key(String)
      case integerKey(Int)
      case other
    }

    var frames: [Frame] = []

    @usableFromInline init() {}

    var path: StructurePath {
      StructurePath(
        frames.compactMap { frame in
          switch frame {
          case .index(let index): index >= 0 ? .index(index) : nil
          case .key(let key): .stringKey(key)
          case .integerKey(let key): .integerKey(key)
          case .other: nil
          }
        }
      )
    }

    func setTopFrame(_ frame: Frame) {
      frames[frames.count - 1] = frame
    }
  }

  extension CBORValue {
    fileprivate var kindDescription: String {
      switch self {
      case .unsigned, .negative: "integer"
      case .bytes: "byte string"
      case .text: "text string"
      case .array: "array"
      case .map: "map"
      case .tagged(let tag, _): "tag \(tag)"
      case .simple: "simple value"
      case .bool: "boolean"
      case .null: "null"
      case .undefined: "undefined"
      case .float, .double: "floating-point number"
      case .raw: "raw item"
      }
    }
  }

  extension DeserializationError {
    init(_ error: CBORError) {
      switch error {
      case .invalidFormat(let message):
        self = .dataCorrupted(message: message)
      case .unsupportedType(let message):
        self = .unsupportedType(message)
      case .insufficientData:
        self = .dataCorrupted(message: "The data ends before the item does")
      case .invalidUTF8String:
        self = .dataCorrupted(message: "A text string is not valid UTF-8")
      }
    }
  }

  /// One decoded CBOR item, read as the type the caller asks for.
  ///
  /// The bytes are decoded by `CBORValue(decoding:options:)`, so well-formedness, UTF-8 validity,
  /// duplicate map keys and the nesting limit are checked by the one decoder. A struct needs text keys;
  /// a dictionary may have keys of any type. An enum case is read as a one-entry map from its name to a
  /// map of its associated values. Tags and simple values are refused, except the bignum tags 2 and 3
  /// where a 128-bit integer is asked for.
  public struct CBORValueDeserializer: CommonDeserializer, ~Escapable {
    public typealias StructDeserializer = CBORValueDeserializer.DictionaryDeserializer

    let value: CBORValue
    let state: CBORDeserializationState

    @usableFromInline
    @_lifetime(immortal)
    init(value: CBORValue, state: CBORDeserializationState) {
      self.value = value
      self.state = state
    }

    public var structurePath: StructurePath { state.path }

    private func mismatch(expected: String) -> DeserializationError {
      .typeMismatch(expected: expected, found: value.kindDescription, at: state.path)
    }

    public consuming func beginStruct() throws(DeserializationError) -> DictionaryDeserializer {
      try beginMap()
    }

    public consuming func beginDictionary() throws(DeserializationError) -> DictionaryDeserializer {
      try beginMap()
    }

    private func beginMap() throws(DeserializationError) -> DictionaryDeserializer {
      guard case .map(let map) = value else { throw mismatch(expected: "map") }
      state.frames.append(.other)
      return DictionaryDeserializer(entries: map.entries, state: state)
    }

    public consuming func beginArray() throws(DeserializationError) -> ArrayDeserializer {
      guard case .array(let elements) = value else { throw mismatch(expected: "array") }
      state.frames.append(.index(-1))
      return ArrayDeserializer(elements: elements, state: state)
    }

    public consuming func deserialize(_: Bool.Type) throws(DeserializationError) -> Bool {
      guard case .bool(let bool) = value else { throw mismatch(expected: "boolean") }
      return bool
    }

    private func integer<T: FixedWidthInteger>(_: T.Type) throws(DeserializationError) -> T {
      let magnitude: UInt128
      let negative: Bool
      switch value {
      case .unsigned(let n):
        (magnitude, negative) = (UInt128(n), false)
      case .negative(let n):
        (magnitude, negative) = (UInt128(n), true)
      case .tagged(let tag, .bytes(let data)) where (tag == 2 || tag == 3) && T.bitWidth == 128:
        guard let big = Self.bignum(data) else {
          throw .dataCorrupted(at: state.path, message: "A bignum does not fit in \(T.self)")
        }
        (magnitude, negative) = (big, tag == 3)
      default:
        throw mismatch(expected: "\(T.self)")
      }
      guard let result = T(exactly: magnitude), !negative || (T.isSigned && result >= 0) else {
        throw .dataCorrupted(at: state.path, message: "\(value.kindDescription) does not fit in \(T.self)")
      }
      return negative ? ~result : result
    }

    private static func bignum(_ data: Data) -> UInt128? {
      var result: UInt128 = 0
      for byte in data {
        guard result >> 120 == 0 else { return nil }
        result = result << 8 | UInt128(byte)
      }
      return result
    }

    public consuming func deserialize(_ type: Int.Type) throws(DeserializationError) -> Int { try integer(type) }
    public consuming func deserialize(_ type: Int8.Type) throws(DeserializationError) -> Int8 { try integer(type) }
    public consuming func deserialize(_ type: Int16.Type) throws(DeserializationError) -> Int16 { try integer(type) }
    public consuming func deserialize(_ type: Int32.Type) throws(DeserializationError) -> Int32 { try integer(type) }
    public consuming func deserialize(_ type: Int64.Type) throws(DeserializationError) -> Int64 { try integer(type) }
    public consuming func deserialize(_ type: Int128.Type) throws(DeserializationError) -> Int128 { try integer(type) }
    public consuming func deserialize(_ type: UInt.Type) throws(DeserializationError) -> UInt { try integer(type) }
    public consuming func deserialize(_ type: UInt8.Type) throws(DeserializationError) -> UInt8 { try integer(type) }
    public consuming func deserialize(_ type: UInt16.Type) throws(DeserializationError) -> UInt16 { try integer(type) }
    public consuming func deserialize(_ type: UInt32.Type) throws(DeserializationError) -> UInt32 { try integer(type) }
    public consuming func deserialize(_ type: UInt64.Type) throws(DeserializationError) -> UInt64 { try integer(type) }
    public consuming func deserialize(_ type: UInt128.Type) throws(DeserializationError) -> UInt128 { try integer(type) }

    /// A float of any width, or an integer, as a `Double`.
    private func double() throws(DeserializationError) -> Double {
      switch value {
      case .double(let double): return double
      case .float(let float): return Double(float)
      case .unsigned(let n): return Double(n)
      case .negative(let n): return -1 - Double(n)
      default: throw mismatch(expected: "number")
      }
    }

    public consuming func deserialize(_ type: Double.Type) throws(DeserializationError) -> Double {
      try double()
    }

    public consuming func deserialize(_ type: Float.Type) throws(DeserializationError) -> Float {
      if case .float(let float) = value { return float }
      let double = try double()
      let result = Float(double)
      guard !(double.isFinite && result.isInfinite) else {
        throw .dataCorrupted(at: state.path, message: "\(double) does not fit in Float")
      }
      return result
    }

    public consuming func deserialize(_: String.Type) throws(DeserializationError) -> String {
      guard case .text(let text) = value else { throw mismatch(expected: "text string") }
      return text
    }

    @_lifetime(copy self)
    public consuming func deserializeString<V: DeserializationStringVisitor & ~Copyable>(_ visitor: borrowing V) throws(DeserializationError) -> V.DeserializedValue {
      guard case .text(let text) = value else { throw mismatch(expected: "text string") }
      return try visitor.visitString(text)
    }

    @_lifetime(copy self)
    public consuming func deserializeBytes<V: DeserializationBytesVisitor & ~Copyable>(_ visitor: borrowing V) throws(DeserializationError) -> V.DeserializedValue {
      guard case .bytes(let data) = value else { throw mismatch(expected: "byte string") }
      return try Self.visitBytes(data, visitor)
    }

    /// `Data.withUnsafeBytes` needs an `Escapable` result, which a visitor's value may not be, so the bytes are copied.
    @_lifetime(immortal)
    private static func visitBytes<V: DeserializationBytesVisitor & ~Copyable>(_ data: Data, _ visitor: borrowing V) throws(DeserializationError) -> V.DeserializedValue {
      let bytes = [UInt8](data)
      return try visitor.visitBytes(bytes.span.bytes)
    }

    public mutating func deserializeNil() throws(DeserializationError) -> Bool {
      switch value {
      case .null, .undefined: true
      default: false
      }
    }

    public consuming func skip() throws(DeserializationError) {}

    public var supportsDeserializeAny: Bool { true }

    @_lifetime(copy self)
    public consuming func deserializeAny<V: CommonDeserializationVisitor>(_ visitor: V) throws(DeserializationError) -> V.DeserializedValue {
      switch value {
      case .unsigned(let n):
        return try visitor.visit(n)
      case .negative(let n):
        if n <= UInt64(Int64.max) { return try visitor.visit(-1 - Int64(n)) }
        return try visitor.visit(-1 - Int128(n))
      case .bytes(let data):
        return try Self.visitBytes(data, visitor)
      case .text(let text):
        return try visitor.visitString(text)
      case .array:
        var array = try beginArray()
        let result = try visitor.visit(deserializer: &array)
        try array.finish()
        return result
      case .map:
        var map = try beginDictionary()
        let result = try visitor.visit(deserializer: &map)
        try map.finish()
        return result
      case .bool(let bool):
        return try visitor.visit(bool)
      case .null, .undefined:
        return try visitor.visitNone()
      case .float(let float):
        return try visitor.visit(float)
      case .double(let double):
        return try visitor.visit(double)
      case .tagged, .simple, .raw:
        throw .unsupportedType(value.kindDescription, at: state.path)
      }
    }
  }

  extension CBORValueDeserializer {
    /// The key of a struct field.
    public struct FieldDeserializer: CommonFieldDeserializer {
      let key: String

      public func deserialize<T: DeserializationField>(_: T.Type) throws(DeserializationError) -> T {
        try T.field(for: key)
      }

      public func matches(_ field: some DeserializationField) -> Bool {
        field.matches(key)
      }
    }

    /// The entries of a map, read as the fields of a struct (text keys) or as a dictionary (any keys).
    public struct DictionaryDeserializer: CommonStructDeserializer, CommonDictionaryDeserializer {
      public typealias FieldDeserializer = CBORValueDeserializer.FieldDeserializer
      public typealias KeyDeserializer = CBORValueDeserializer
      public typealias ValueDeserializer = CBORValueDeserializer

      let entries: [CBORMap.Entry]
      let state: CBORDeserializationState
      var next = 0

      init(entries: [CBORMap.Entry], state: CBORDeserializationState) {
        self.entries = entries
        self.state = state
      }

      public var capacityHint: Int? { entries.count }
      public var structurePath: StructurePath { state.path }

      private mutating func nextTextKey() throws(DeserializationError) -> String? {
        guard next < entries.count else { return nil }
        guard case .text(let key) = entries[next].key else {
          throw .typeMismatch(expected: "text key", found: entries[next].key.kindDescription, at: state.path)
        }
        state.setTopFrame(.key(key))
        next += 1
        return key
      }

      public mutating func nextField() throws(DeserializationError) -> FieldDeserializer? {
        try nextTextKey().map { FieldDeserializer(key: $0) }
      }

      public mutating func nextKey() throws(DeserializationError) -> String? {
        try nextTextKey()
      }

      @_lifetime(&self)
      public mutating func nextKeyDeserializer() throws(DeserializationError) -> CBORValueDeserializer? {
        guard next < entries.count else { return nil }
        let key = entries[next].key
        switch key {
        case .text(let text): state.setTopFrame(.key(text))
        case .unsigned(let n): state.setTopFrame(Int(exactly: n).map { .integerKey($0) } ?? .other)
        default: state.setTopFrame(.other)
        }
        next += 1
        return CBORValueDeserializer(value: key, state: state)
      }

      @_lifetime(&self)
      public mutating func nextValue() throws(DeserializationError) -> CBORValueDeserializer {
        precondition(next > 0, "nextValue() must follow nextField(), nextKey() or nextKeyDeserializer()")
        return CBORValueDeserializer(value: entries[next - 1].value, state: state)
      }

      @_lifetime(&self)
      public mutating func expectField(required: Bool, matchingClosure: (UTF8Span) -> Bool) throws(DeserializationError) -> CBORValueDeserializer? {
        guard next < entries.count, case .text(let key) = entries[next].key, matchingClosure(key.utf8Span) else { return nil }
        state.setTopFrame(.key(key))
        next += 1
        return CBORValueDeserializer(value: entries[next - 1].value, state: state)
      }

      public consuming func finish() throws(DeserializationError) {
        state.frames.removeLast()
      }
    }

    public struct ArrayDeserializer: CommonArrayDeserializer {
      public typealias ElementDeserializer = CBORValueDeserializer

      let elements: [CBORValue]
      let state: CBORDeserializationState
      var next = 0

      init(elements: [CBORValue], state: CBORDeserializationState) {
        self.elements = elements
        self.state = state
      }

      public var capacityHint: Int? { elements.count }
      public var structurePath: StructurePath { state.path }

      @_lifetime(&self)
      public mutating func nextElement() throws(DeserializationError) -> CBORValueDeserializer? {
        guard next < elements.count else { return nil }
        state.setTopFrame(.index(next))
        next += 1
        return CBORValueDeserializer(value: elements[next - 1], state: state)
      }

      public consuming func finish() throws(DeserializationError) {
        state.frames.removeLast()
      }
    }
  }
#endif
