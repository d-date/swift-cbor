#if Serialization && canImport(Serialization)
  import CBOR
  import Serialization

  #if canImport(FoundationEssentials)
    import FoundationEssentials
  #else
    import Foundation
  #endif

  /// The read position and the path of one document, shared by every deserializer of it.
  ///
  /// The deserializers do not copy the input: they move `decoder` over it, and the checks of `CBORValue(decoding:options:)` (well-formedness, UTF-8, the nesting limit, indefinite lengths, duplicate keys) are made by that decoder's own routines as each item is read. What a type leaves unread is read and checked when its container finishes.
  struct CBORReader {
    enum Frame {
      case index(Int)
      case key(offset: Int, count: Int)
      /// A text key in chunks, at this offset; read again only to build a path.
      case chunkedKey(offset: Int)
      case integerKey(Int)
      case other
    }

    struct KeyRange {
      var offset: Int
      var count: Int
    }

    var decoder: CBORValueDecoder
    var frames: [Frame] = []
    /// The text keys of the open maps, each map's keys after those of the maps around it.
    var seen: [KeyRange] = []
    /// Whether a deserializer was handed out for an item that nobody has read yet.
    var outstanding = false

    init(buffer: UnsafeRawBufferPointer, options: CBORDecodingOptions) {
      decoder = CBORValueDecoder(data: buffer, options: options)
      frames.reserveCapacity(8)
      seen.reserveCapacity(32)
    }

    var path: StructurePath {
      StructurePath(
        frames.compactMap { frame in
          switch frame {
          case .index(let index): index >= 0 ? .index(index) : nil
          case .key(let offset, let count):
            .stringKey(String(decoding: UnsafeRawBufferPointer(rebasing: decoder.data[offset..<offset + count]), as: UTF8.self))
          case .chunkedKey(let offset): chunkedKey(at: offset).map { .stringKey($0) }
          case .integerKey(let key): .integerKey(key)
          case .other: nil
          }
        }
      )
    }

    private func chunkedKey(at offset: Int) -> String? {
      var copy = decoder
      copy.offset = offset
      copy.depth = 0
      return (try? copy.decode())?.textValue
    }

    mutating func setTopFrame(_ frame: Frame) {
      frames[frames.count - 1] = frame
    }

    /// The initial byte of the next item, once the item may start: not a stray break, not too deep.
    mutating func head() throws(CBORError) -> UInt8 {
      guard decoder.offset < decoder.data.count else { throw .truncated }
      let byte = decoder.data[decoder.offset]
      if byte == 0xFF { throw .malformed("Break outside an indefinite-length item") }
      guard decoder.depth < decoder.options.maxDepth else { throw .nestingTooDeep }
      return byte
    }

    /// Reads the next item and drops it, which checks it completely.
    mutating func skip() throws(CBORError) {
      outstanding = false
      try decoder.skip()
    }

    var nextKind: String {
      guard decoder.offset < decoder.data.count else { return "end of data" }
      let byte = decoder.data[decoder.offset]
      switch byte >> 5 {
      case 0, 1: return "integer"
      case 2: return "byte string"
      case 3: return "text string"
      case 4: return "array"
      case 5: return "map"
      case 6: return "tag"
      default:
        switch byte & 0x1F {
        case 20, 21: return "boolean"
        case 22: return "null"
        case 23: return "undefined"
        case 25, 26, 27: return "floating-point number"
        default: return "simple value"
        }
      }
    }
  }

  extension DeserializationError {
    /// Every case is listed, so that a case added to `CBORError` is sorted here before the package builds.
    init(_ error: CBORError, at path: StructurePath? = nil) {
      switch error {
      case .truncated, .malformed, .invalidUTF8, .duplicateMapKey, .nestingTooDeep, .indefiniteLengthNotAllowed, .trailingBytes, .notDeterministic, .unsupportedMapKey:
        self = .dataCorrupted(at: path, message: error.description)
      }
    }
  }

  @inline(__always)
  private func convert<T>(_ reader: UnsafeMutablePointer<CBORReader>, _ body: () throws(CBORError) -> T) throws(DeserializationError) -> T {
    do throws(CBORError) {
      return try body()
    } catch {
      throw DeserializationError(error, at: reader.pointee.path)
    }
  }

  /// One item of the input, read as the type the caller asks for.
  ///
  /// A struct needs text keys; a dictionary may have keys of any type. An enum case is read as a one-entry map from its name to a map of its associated values. Tags and simple values are refused, except the bignum tags 2 and 3 where a 128-bit integer is asked for.
  public struct CBORStreamDeserializer: CommonDeserializer, ~Escapable {
    public typealias StructDeserializer = CBORStreamDeserializer.DictionaryDeserializer

    let reader: UnsafeMutablePointer<CBORReader>

    @_lifetime(immortal)
    init(reader: UnsafeMutablePointer<CBORReader>) {
      self.reader = reader
    }

    public var structurePath: StructurePath { reader.pointee.path }

    private func mismatch(expected: String) -> DeserializationError {
      .typeMismatch(expected: expected, found: reader.pointee.nextKind, at: reader.pointee.path)
    }

    public consuming func beginStruct() throws(DeserializationError) -> DictionaryDeserializer {
      try beginMap()
    }

    public consuming func beginDictionary() throws(DeserializationError) -> DictionaryDeserializer {
      try beginMap()
    }

    private func beginMap() throws(DeserializationError) -> DictionaryDeserializer {
      let byte = try convert(reader) { () throws(CBORError) in try reader.pointee.head() }
      guard byte >> 5 == 5 else { throw mismatch(expected: "map") }
      reader.pointee.outstanding = false
      reader.pointee.decoder.offset += 1
      let count = try convert(reader) { () throws(CBORError) -> Int? in
        let count = try reader.pointee.decoder.length(byte & 0x1F)
        if let count {
          // An entry is a key and a value, at least two bytes.
          guard count <= (reader.pointee.decoder.data.count - reader.pointee.decoder.offset) / 2 else { throw .truncated }
        }
        return count
      }
      reader.pointee.decoder.depth += 1
      reader.pointee.frames.append(.other)
      return DictionaryDeserializer(reader: reader, remaining: count ?? -1)
    }

    public consuming func beginArray() throws(DeserializationError) -> ArrayDeserializer {
      let byte = try convert(reader) { () throws(CBORError) in try reader.pointee.head() }
      guard byte >> 5 == 4 else { throw mismatch(expected: "array") }
      reader.pointee.outstanding = false
      reader.pointee.decoder.offset += 1
      let count = try convert(reader) { () throws(CBORError) -> Int? in
        let count = try reader.pointee.decoder.length(byte & 0x1F)
        if let count {
          // An element is at least one byte.
          guard count <= reader.pointee.decoder.data.count - reader.pointee.decoder.offset else { throw .truncated }
        }
        return count
      }
      reader.pointee.decoder.depth += 1
      reader.pointee.frames.append(.index(-1))
      return ArrayDeserializer(reader: reader, remaining: count ?? -1)
    }

    public consuming func deserialize(_: Bool.Type) throws(DeserializationError) -> Bool {
      let byte = try convert(reader) { () throws(CBORError) in try reader.pointee.head() }
      guard byte == 0xF4 || byte == 0xF5 else { throw mismatch(expected: "boolean") }
      reader.pointee.outstanding = false
      reader.pointee.decoder.offset += 1
      return byte == 0xF5
    }

    private func integer<T: FixedWidthInteger>(_: T.Type) throws(DeserializationError) -> T {
      let byte = try convert(reader) { () throws(CBORError) in try reader.pointee.head() }
      let magnitude: UInt128
      let negative: Bool
      switch byte >> 5 {
      case 0, 1:
        reader.pointee.outstanding = false
        reader.pointee.decoder.offset += 1
        let n = try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.argument(byte & 0x1F) }
        (magnitude, negative) = (UInt128(n), byte >> 5 == 1)
      case 6 where T.bitWidth == 128:
        let start = reader.pointee.decoder.offset
        reader.pointee.outstanding = false
        reader.pointee.decoder.offset += 1
        let tag = try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.argument(byte & 0x1F) }
        guard tag == 2 || tag == 3 else {
          reader.pointee.decoder.offset = start
          throw mismatch(expected: "\(T.self)")
        }
        reader.pointee.decoder.depth += 1
        defer { reader.pointee.decoder.depth -= 1 }
        let kind = reader.pointee.nextKind
        let content = try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.decode() }
        guard case .bytes(let data) = content else {
          throw .typeMismatch(expected: "byte string", found: kind, at: reader.pointee.path)
        }
        guard let big = Self.bignum(data) else {
          throw .dataCorrupted(at: reader.pointee.path, message: "A bignum does not fit in \(T.self)")
        }
        (magnitude, negative) = (big, tag == 3)
      default:
        throw mismatch(expected: "\(T.self)")
      }
      guard let result = T(exactly: magnitude), !negative || (T.isSigned && result >= 0) else {
        throw .dataCorrupted(at: reader.pointee.path, message: "integer does not fit in \(T.self)")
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

    /// A number as it lies in the input, so that each target type rounds it once.
    private enum Number {
      case integer(Int128)
      /// A half or single float, which a `Float` holds exactly.
      case single(Float)
      case double(Double)
    }

    private func number() throws(DeserializationError) -> Number {
      let byte = try convert(reader) { () throws(CBORError) in try reader.pointee.head() }
      let info = byte & 0x1F
      switch byte >> 5 {
      case 0, 1:
        reader.pointee.outstanding = false
        reader.pointee.decoder.offset += 1
        let n = try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.argument(info) }
        return .integer(byte >> 5 == 0 ? Int128(n) : -1 - Int128(n))
      case 7 where (25...27).contains(info):
        reader.pointee.outstanding = false
        reader.pointee.decoder.offset += 1
        let bits = try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.argument(info) }
        switch info {
        case 25: return .single(CBORValueDecoder.float(halfBits: UInt16(bits)))
        case 26: return .single(Float(bitPattern: UInt32(bits)))
        default: return .double(Double(bitPattern: bits))
        }
      default:
        throw mismatch(expected: "number")
      }
    }

    public consuming func deserialize(_ type: Double.Type) throws(DeserializationError) -> Double {
      switch try number() {
      case .integer(let value): Double(value)
      case .single(let value): Double(value)
      case .double(let value): value
      }
    }

    /// Reads the item as a `Float16`, rounded once from the number as read.
    ///
    /// - Parameter type: The type to read, `Float16`.
    /// - Returns: The rounded number.
    /// - Throws: A `DeserializationError`, as the default does, when the number overflows to infinity or underflows to zero.
    public consuming func deserialize(_ type: Float16.Type) throws(DeserializationError) -> Float16 {
      let result: Float16
      let source: Double
      switch try number() {
      case .integer(let value):
        result = Float16(value)
        source = Double(value)
      case .single(let value):
        result = Float16(value)
        source = Double(value)
      case .double(let value):
        result = Float16(value)
        source = value
      }
      guard !source.isFinite || !(result.isInfinite || (result == 0 && source != 0)) else {
        throw .dataCorrupted(at: reader.pointee.path, message: "Number \(source) is not representable as Float16")
      }
      return result
    }

    public consuming func deserialize(_ type: Float.Type) throws(DeserializationError) -> Float {
      switch try number() {
      case .integer(let value):
        return Float(value)
      case .single(let value):
        return value
      case .double(let value):
        let result = Float(value)
        guard !value.isFinite || !(result.isInfinite || (result == 0 && value != 0)) else {
          throw .dataCorrupted(at: reader.pointee.path, message: "\(value) does not fit in Float")
        }
        return result
      }
    }

    public consuming func deserialize(_: String.Type) throws(DeserializationError) -> String {
      let byte = try convert(reader) { () throws(CBORError) in try reader.pointee.head() }
      guard byte >> 5 == 3 else { throw mismatch(expected: "text string") }
      reader.pointee.outstanding = false
      reader.pointee.decoder.offset += 1
      return try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.textString(byte & 0x1F) }
    }

    @_lifetime(copy self)
    public consuming func deserializeString<V: DeserializationStringVisitor & ~Copyable>(_ visitor: borrowing V) throws(DeserializationError) -> V.DeserializedValue {
      let byte = try convert(reader) { () throws(CBORError) in try reader.pointee.head() }
      guard byte >> 5 == 3 else { throw mismatch(expected: "text string") }
      return try visitText(byte, visitor)
    }

    /// A definite text string is lent to the visitor from the input, which outlives the deserializer.
    @_lifetime(copy self)
    private func visitText<V: DeserializationStringVisitor & ~Copyable>(_ byte: UInt8, _ visitor: borrowing V) throws(DeserializationError) -> V.DeserializedValue {
      reader.pointee.outstanding = false
      reader.pointee.decoder.offset += 1
      guard byte & 0x1F != 31 else {
        return try visitor.visitString(try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.textString(31) })
      }
      let text = try convert(reader) { () throws(CBORError) in
        let count = try reader.pointee.decoder.length(byte & 0x1F)!
        return try reader.pointee.decoder.take(count)
      }
      let ascii = try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.validateText(text) }
      let span = UTF8Span(unchecked: Span(_unsafeBytes: text), isKnownASCII: ascii)
      return try visitor.visitBorrowedUTF8Bytes(_overrideLifetime(span, copying: self))
    }

    @_lifetime(copy self)
    public consuming func deserializeBytes<V: DeserializationBytesVisitor & ~Copyable>(_ visitor: borrowing V) throws(DeserializationError) -> V.DeserializedValue {
      let byte = try convert(reader) { () throws(CBORError) in try reader.pointee.head() }
      guard byte >> 5 == 2 else { throw mismatch(expected: "byte string") }
      return try visitBytes(byte, visitor)
    }

    /// A definite byte string is lent to the visitor from the input, which outlives the deserializer.
    @_lifetime(copy self)
    private func visitBytes<V: DeserializationBytesVisitor & ~Copyable>(_ byte: UInt8, _ visitor: borrowing V) throws(DeserializationError) -> V.DeserializedValue {
      reader.pointee.outstanding = false
      reader.pointee.decoder.offset += 1
      let count = try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.length(byte & 0x1F) }
      guard let count else {
        let joined = try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.chunks(majorType: 2) }
        let bytes = [UInt8](joined)
        return try visitor.visitBytes(bytes.span.bytes)
      }
      let slice = try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.take(count) }
      return try visitor.visitBorrowedBytes(_overrideLifetime(RawSpan(_unsafeBytes: slice), copying: self))
    }

    public mutating func deserializeNil() throws(DeserializationError) -> Bool {
      let byte = try convert(reader) { () throws(CBORError) in try reader.pointee.head() }
      guard byte == 0xF6 || byte == 0xF7 else { return false }
      reader.pointee.outstanding = false
      reader.pointee.decoder.offset += 1
      return true
    }

    public consuming func skip() throws(DeserializationError) {
      try convert(reader) { () throws(CBORError) in try reader.pointee.skip() }
    }

    public var supportsDeserializeAny: Bool { true }

    @_lifetime(copy self)
    public consuming func deserializeAny<V: CommonDeserializationVisitor>(_ visitor: V) throws(DeserializationError) -> V.DeserializedValue {
      let byte = try convert(reader) { () throws(CBORError) in try reader.pointee.head() }
      let info = byte & 0x1F
      switch byte >> 5 {
      case 0:
        reader.pointee.outstanding = false
        reader.pointee.decoder.offset += 1
        return try visitor.visit(try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.argument(info) })
      case 1:
        reader.pointee.outstanding = false
        reader.pointee.decoder.offset += 1
        let n = try convert(reader) { () throws(CBORError) in try reader.pointee.decoder.argument(info) }
        if n <= UInt64(Int64.max) { return try visitor.visit(-1 - Int64(n)) }
        return try visitor.visit(-1 - Int128(n))
      case 2:
        return try visitBytes(byte, visitor)
      case 3:
        return try visitText(byte, visitor)
      case 4:
        var array = try beginArray()
        let result = try visitor.visit(deserializer: &array)
        try array.finish()
        return result
      case 5:
        var map = try beginDictionary()
        let result = try visitor.visit(deserializer: &map)
        try map.finish()
        return result
      case 6:
        throw .unsupportedType("tag", at: reader.pointee.path)
      default:
        switch info {
        case 20, 21:
          return try visitor.visit(try deserialize(Bool.self))
        case 22:
          reader.pointee.outstanding = false
          reader.pointee.decoder.offset += 1
          return try visitor.visitNone()
        case 23:
          throw .unsupportedType("undefined", at: reader.pointee.path)
        case 25, 26:
          return try visitor.visit(try deserialize(Float.self))
        case 27:
          return try visitor.visit(try deserialize(Double.self))
        default:
          throw .unsupportedType("simple value", at: reader.pointee.path)
        }
      }
    }
  }

  extension CBORStreamDeserializer {
    /// The key of a struct field, as it lies in the input or, for an indefinite-length key, joined.
    ///
    /// It points into the input, so it is non-escapable like the deserializer it came from.
    public struct FieldDeserializer: CommonFieldDeserializer, ~Escapable {
      let bytes: UnsafeRawBufferPointer
      let ascii: Bool
      let joined: String?

      @_lifetime(immortal)
      init(bytes: UnsafeRawBufferPointer, ascii: Bool, joined: String?) {
        self.bytes = bytes
        self.ascii = ascii
        self.joined = joined
      }

      public func deserialize<T: DeserializationField>(_: T.Type) throws(DeserializationError) -> T {
        if let joined { return try T.field(for: joined) }
        return try T.field(for: UTF8Span(unchecked: Span(_unsafeBytes: bytes), isKnownASCII: ascii))
      }

      public func matches(_ field: some DeserializationField) -> Bool {
        if let joined { return field.matches(joined) }
        return field.matches(UTF8Span(unchecked: Span(_unsafeBytes: bytes), isKnownASCII: ascii))
      }
    }

    /// The entries of a map, read as the fields of a struct (text keys) or as a dictionary (any keys).
    public struct DictionaryDeserializer: CommonStructDeserializer, CommonDictionaryDeserializer {
      public typealias FieldDeserializer = CBORStreamDeserializer.FieldDeserializer
      public typealias KeyDeserializer = CBORStreamDeserializer
      public typealias ValueDeserializer = CBORStreamDeserializer

      enum Key {
        case text(offset: Int, count: Int, ascii: Bool)
        case other(CBORValue)
      }

      let reader: UnsafeMutablePointer<CBORReader>
      /// Entries left, or -1 until the break of an indefinite-length map.
      var remaining: Int
      let base: Int
      /// The keys that are not definite-length text strings, with the text ones among them.
      var other: CBORMap?
      var keyStart = 0
      /// Whether the value of the key last returned is still unread.
      var valuePending = false
      /// Positions in `seen` (plus one) by hash of the key, once the map has more keys than a scan is quicker for.
      var table: [Int32] = []

      private static var indexThreshold: Int { 16 }

      /// Seeded per process, so a sender cannot choose keys that share a slot.
      private static func hash(_ bytes: UnsafeRawBufferPointer) -> Int {
        var hasher = Hasher()
        hasher.combine(bytes: bytes)
        return hasher.finalize()
      }

      /// Taken from the document's reservation budget as the map begins, so that nested maps share it.
      let reservation: Int?

      init(reader: UnsafeMutablePointer<CBORReader>, remaining: Int) {
        self.reader = reader
        self.remaining = remaining
        base = reader.pointee.seen.count
        reservation = remaining >= 0 ? reader.pointee.decoder.reservation(for: remaining, bytesEach: 2) : nil
      }

      public var capacityHint: Int? { reservation }
      public var structurePath: StructurePath { reader.pointee.path }

      private mutating func scanKey() throws(CBORError) -> Key? {
        if reader.pointee.outstanding { try reader.pointee.skip() }
        if valuePending {
          valuePending = false
          try reader.pointee.skip()
        }
        if remaining == 0 { return nil }
        if remaining < 0 {
          let decoder = reader.pointee.decoder
          guard decoder.offset < decoder.data.count else { throw .truncated }
          if decoder.data[decoder.offset] == 0xFF {
            reader.pointee.decoder.offset += 1
            remaining = 0
            return nil
          }
        } else {
          remaining -= 1
        }
        reader.pointee.setTopFrame(.other)
        valuePending = true
        keyStart = reader.pointee.decoder.offset
        let byte = try reader.pointee.head()
        if byte >> 5 == 3 && byte & 0x1F != 31 {
          reader.pointee.decoder.offset += 1
          let count = try reader.pointee.decoder.length(byte & 0x1F)!
          let text = try reader.pointee.decoder.take(count)
          let ascii = try reader.pointee.decoder.validateText(text)
          let offset = reader.pointee.decoder.offset - count
          try checkDuplicate(text: text)
          remember(offset: offset, count: count)
          return .text(offset: offset, count: count, ascii: ascii)
        }
        let key = try reader.pointee.decoder.decode()
        if case .text(let text) = key {
          var text = text
          var failure: CBORError?
          text.withUTF8 { bytes in
            do throws(CBORError) { try checkDuplicate(text: UnsafeRawBufferPointer(bytes)) } catch { failure = error }
          }
          if let failure { throw failure }
        }
        if other == nil { other = CBORMap() }
        try other!.append(key, .null)
        return .other(key)
      }

      private func range(_ range: CBORReader.KeyRange) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(rebasing: reader.pointee.decoder.data[range.offset..<range.offset + range.count])
      }

      private func checkDuplicate(text: UnsafeRawBufferPointer) throws(CBORError) {
        if table.isEmpty {
          for index in base..<reader.pointee.seen.count {
            let seen = reader.pointee.seen[index]
            if seen.count == text.count, equalBytes(range(seen), text) { throw .duplicateMapKey }
          }
        } else {
          let mask = table.count - 1
          var slot = Self.hash(text) & mask
          while table[slot] != 0 {
            let seen = reader.pointee.seen[base + Int(table[slot]) - 1]
            if seen.count == text.count, equalBytes(range(seen), text) { throw .duplicateMapKey }
            slot = (slot + 1) & mask
          }
        }
        if let other, other[.text(String(decoding: text, as: UTF8.self))] != nil {
          throw .duplicateMapKey
        }
      }

      /// Records the key just checked.
      private mutating func remember(offset: Int, count: Int) {
        reader.pointee.seen.append(.init(offset: offset, count: count))
        let keys = reader.pointee.seen.count - base
        if keys > Self.indexThreshold && keys * 2 > table.count {
          table = [Int32](repeating: 0, count: Swift.max(64, table.count * 2))
          for position in 0..<keys { insert(position) }
        } else if !table.isEmpty {
          insert(keys - 1)
        }
      }

      private mutating func insert(_ position: Int) {
        let mask = table.count - 1
        var slot = Self.hash(range(reader.pointee.seen[base + position])) & mask
        while table[slot] != 0 { slot = (slot + 1) & mask }
        table[slot] = Int32(position + 1)
      }

      private mutating func nextKeyOrNil() throws(DeserializationError) -> Key? {
        do throws(CBORError) {
          return try scanKey()
        } catch {
          throw DeserializationError(error, at: reader.pointee.path)
        }
      }

      private func notText(_ key: CBORValue) -> DeserializationError {
        let kind: String
        switch key {
        case .unsigned, .negative: kind = "integer"
        case .bytes: kind = "byte string"
        case .array: kind = "array"
        case .map: kind = "map"
        case .tagged: kind = "tag"
        case .bool: kind = "boolean"
        case .null: kind = "null"
        case .undefined: kind = "undefined"
        case .float, .double: kind = "floating-point number"
        case .simple, .raw, .text: kind = "simple value"
        }
        return .typeMismatch(expected: "text key", found: kind, at: reader.pointee.path)
      }

      @_lifetime(immortal)
      public mutating func nextField() throws(DeserializationError) -> FieldDeserializer? {
        guard let key = try nextKeyOrNil() else { return nil }
        switch key {
        case .text(let offset, let count, let ascii):
          reader.pointee.setTopFrame(.key(offset: offset, count: count))
          let bytes = UnsafeRawBufferPointer(rebasing: reader.pointee.decoder.data[offset..<offset + count])
          return FieldDeserializer(bytes: bytes, ascii: ascii, joined: nil)
        case .other(.text(let text)):
          reader.pointee.setTopFrame(.chunkedKey(offset: keyStart))
          return FieldDeserializer(bytes: UnsafeRawBufferPointer(start: nil, count: 0), ascii: false, joined: text)
        case .other(let key):
          throw notText(key)
        }
      }

      public mutating func nextKey() throws(DeserializationError) -> String? {
        guard let key = try nextKeyOrNil() else { return nil }
        switch key {
        case .text(let offset, let count, _):
          reader.pointee.setTopFrame(.key(offset: offset, count: count))
          return String(decoding: UnsafeRawBufferPointer(rebasing: reader.pointee.decoder.data[offset..<offset + count]), as: UTF8.self)
        case .other(.text(let text)):
          reader.pointee.setTopFrame(.chunkedKey(offset: keyStart))
          return text
        case .other(let key):
          throw notText(key)
        }
      }

      private func frame(for key: Key) -> CBORReader.Frame {
        switch key {
        case .text(let offset, let count, _): .key(offset: offset, count: count)
        case .other(.text): .chunkedKey(offset: keyStart)
        case .other(.unsigned(let n)): Int(exactly: n).map { .integerKey($0) } ?? .other
        case .other(.negative(let n)): Int(exactly: n).map { .integerKey(-1 - $0) } ?? .other
        case .other: .other
        }
      }

      @_lifetime(&self)
      public mutating func nextKeyDeserializer() throws(DeserializationError) -> CBORStreamDeserializer? {
        guard let key = try nextKeyOrNil() else { return nil }
        reader.pointee.setTopFrame(frame(for: key))
        reader.pointee.decoder.offset = keyStart
        reader.pointee.outstanding = true
        return CBORStreamDeserializer(reader: reader)
      }

      @_lifetime(&self)
      public mutating func nextValue() throws(DeserializationError) -> CBORStreamDeserializer {
        precondition(reader.pointee.decoder.offset > 0, "nextValue() must follow nextField(), nextKey() or nextKeyDeserializer()")
        if reader.pointee.outstanding {
          try convert(reader) { () throws(CBORError) in try reader.pointee.skip() }
        }
        valuePending = false
        reader.pointee.outstanding = true
        return CBORStreamDeserializer(reader: reader)
      }

      @_lifetime(&self)
      public mutating func expectField(required: Bool, matchingClosure: (UTF8Span) -> Bool) throws(DeserializationError) -> CBORStreamDeserializer? {
        guard !reader.pointee.outstanding, !valuePending, remaining != 0 else { return nil }
        var peek = reader.pointee.decoder
        if remaining < 0 {
          guard peek.offset < peek.data.count, peek.data[peek.offset] != 0xFF else { return nil }
        }
        guard peek.offset < peek.data.count else { return nil }
        let byte = peek.data[peek.offset]
        guard byte >> 5 == 3, byte & 0x1F != 31 else { return nil }
        peek.offset += 1
        let text: UnsafeRawBufferPointer
        let ascii: Bool
        do throws(CBORError) {
          guard let count = try peek.length(byte & 0x1F) else { return nil }
          text = try peek.take(count)
          ascii = try peek.validateText(text)
        } catch {
          reader.pointee.setTopFrame(.other)
          throw DeserializationError(error, at: reader.pointee.path)
        }
        guard matchingClosure(UTF8Span(unchecked: Span(_unsafeBytes: text), isKnownASCII: ascii)) else { return nil }
        guard let key = try nextKeyOrNil(), case .text(let offset, let count, _) = key else { return nil }
        reader.pointee.setTopFrame(.key(offset: offset, count: count))
        valuePending = false
        reader.pointee.outstanding = true
        return CBORStreamDeserializer(reader: reader)
      }

      public consuming func finish() throws(DeserializationError) {
        while let key = try nextKeyOrNil() {
          reader.pointee.setTopFrame(frame(for: key))
        }
        reader.pointee.seen.removeSubrange(base...)
        reader.pointee.decoder.depth -= 1
        reader.pointee.frames.removeLast()
      }
    }

    public struct ArrayDeserializer: CommonArrayDeserializer {
      public typealias ElementDeserializer = CBORStreamDeserializer

      let reader: UnsafeMutablePointer<CBORReader>
      var remaining: Int
      var index = 0

      /// Taken from the document's reservation budget as the array begins, so that nested arrays share it.
      let reservation: Int?

      init(reader: UnsafeMutablePointer<CBORReader>, remaining: Int) {
        self.reader = reader
        self.remaining = remaining
        reservation = remaining >= 0 ? reader.pointee.decoder.reservation(for: remaining, bytesEach: 1) : nil
      }

      public var capacityHint: Int? { reservation }
      public var structurePath: StructurePath { reader.pointee.path }

      private mutating func advance() throws(CBORError) -> Bool {
        if reader.pointee.outstanding { try reader.pointee.skip() }
        if remaining == 0 { return false }
        if remaining < 0 {
          let decoder = reader.pointee.decoder
          guard decoder.offset < decoder.data.count else { throw .truncated }
          if decoder.data[decoder.offset] == 0xFF {
            reader.pointee.decoder.offset += 1
            remaining = 0
            return false
          }
        } else {
          remaining -= 1
        }
        return true
      }

      @_lifetime(&self)
      public mutating func nextElement() throws(DeserializationError) -> CBORStreamDeserializer? {
        guard try convert(reader, { () throws(CBORError) in try advance() }) else { return nil }
        reader.pointee.setTopFrame(.index(index))
        index += 1
        reader.pointee.outstanding = true
        return CBORStreamDeserializer(reader: reader)
      }

      public consuming func finish() throws(DeserializationError) {
        while try convert(reader, { () throws(CBORError) in try advance() }) {
          reader.pointee.setTopFrame(.index(index))
          index += 1
          try convert(reader) { () throws(CBORError) in try reader.pointee.skip() }
        }
        reader.pointee.decoder.depth -= 1
        reader.pointee.frames.removeLast()
      }
    }
  }
#endif
