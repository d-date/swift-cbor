#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// Why bytes could not be read as CBOR, a map could not take a key, or a value could not be encoded deterministically.
///
/// A minor release may add cases, so a `switch` outside this package needs an `@unknown default`. Match the case, not the text: ``description`` and the message of ``malformed(_:)`` are written for people and may change in any release.
@nonexhaustive
public enum CBORError: Error, Hashable, Sendable, CustomStringConvertible {
  /// The input ends before an item does: inside a head, a string's content or an indefinite-length item, or where a definite-length array or map counts more elements or entries than the bytes left could hold.
  ///
  /// Empty input and a length beyond `Int` are truncated too, the latter because no buffer could hold it, which keeps the case the same on 32-bit and 64-bit platforms. Empty input to ``Swift/Array/init(decodingSequence:options:)`` is the empty sequence instead, and ``CBORSequenceDecoder/next()`` returns `nil` for an item cut short.
  case truncated

  /// The input is not well-formed (RFC 8949 Appendix F) however it continues: reserved additional information (28-30), indefinite length on an integer or a tag, a break outside an indefinite-length item, a chunk of an indefinite-length string that is not a definite-length string of its type, or a simple value below 32 in the two-byte form.
  ///
  /// The message names which, for people to read.
  case malformed(String)

  /// A text string, or one chunk of an indefinite-length text string, is not valid UTF-8 (§5.3.1).
  case invalidUTF8

  /// A map in the input repeats a key, or ``CBORMap/append(_:_:)`` was given a key the map already holds.
  ///
  /// Keys are compared by ``CBORValue``'s equality, so `1.0` written in two widths is one key.
  case duplicateMapKey

  /// The input nests deeper than ``CBORDecodingOptions/maxDepth``, or ``CBORValue/deterministicEncoding()`` reads back a ``CBORValue/raw(_:)`` item that nests deeper than ``CBORDecodingOptions/defaultMaxDepth``.
  case nestingTooDeep

  /// The input holds an indefinite-length string, array or map and ``CBORDecodingOptions/allowsIndefiniteLength`` is off.
  case indefiniteLengthNotAllowed

  /// Bytes follow the one item the input must hold.
  case trailingBytes

  /// ``CBORValue/deterministicEncoding()`` met a ``CBORValue/raw(_:)`` item whose bytes are not in Core Deterministic Encoding (§4.2.1).
  case notDeterministic

  /// A key given to ``CBORMap`` is or holds a ``CBORValue/raw(_:)`` item, whose bytes the map cannot compare with other keys.
  case unsupportedMapKey

  /// A sentence for people, not for matching.
  public var description: String {
    switch self {
    case .truncated: "The input ends before the item does"
    case .malformed(let message): "The input is not well-formed CBOR: \(message)"
    case .invalidUTF8: "A text string is not valid UTF-8"
    case .duplicateMapKey: "A map repeats a key"
    case .nestingTooDeep: "The input nests deeper than the maximum depth"
    case .indefiniteLengthNotAllowed: "Indefinite length is not accepted"
    case .trailingBytes: "Bytes follow the top-level item"
    case .notDeterministic: "A raw item is not in deterministic encoding"
    case .unsupportedMapKey: "A map key cannot hold a raw item"
    }
  }
}

/// How strictly ``CBORValue/init(decoding:options:)`` reads its input, and the CBOR Sequence decoders each item.
///
/// Well-formedness (RFC 8949 §3, Appendix F) is always required, and so is basic validity (§5.3.1): text strings must be valid UTF-8 and a map must not repeat a key. Tag validity (§5.3.2) is not checked, as no tag is known to the decoder: `c2 01` decodes to `2(1)` and `c1 61 61` to `1("a")`.
///
/// The options narrow nothing else: half-precision floats, every tag and simple values 0–19 are still read. A protocol that forbids them checks the decoded value.
public struct CBORDecodingOptions: Hashable, Sendable {
  /// The deepest nesting accepted, counting the top-level item as 1; deeper input throws ``CBORError/nestingTooDeep``.
  ///
  /// Decoding, comparing, hashing, encoding and releasing a value recurse once per level, so a large value costs stack. One level of nesting costs the sender a single byte (`81 81 81 …`), so an unbounded depth is a stack overflow on input of the attacker's choosing.
  public var maxDepth: Int

  /// Whether indefinite-length strings, arrays and maps (§3.2) are read; when off, they throw ``CBORError/indefiniteLengthNotAllowed``.
  ///
  /// Protocols that require deterministic encoding (§4.2.1) turn this off.
  public var allowsIndefiniteLength: Bool

  /// A depth that real documents stay far below (COSE, CWT and mdoc nest under ten levels) and that a 512 KB thread stack, the size of a Dispatch worker thread's, still decodes.
  public static let defaultMaxDepth = 64

  /// Options with ``defaultMaxDepth`` and indefinite lengths accepted unless given otherwise.
  ///
  /// - Parameters:
  ///   - maxDepth: The deepest nesting accepted, counting the top-level item as 1.
  ///   - allowsIndefiniteLength: Whether indefinite-length strings, arrays and maps are read.
  public init(maxDepth: Int = defaultMaxDepth, allowsIndefiniteLength: Bool = true) {
    self.maxDepth = maxDepth
    self.allowsIndefiniteLength = allowsIndefiniteLength
  }
}

extension CBORValue {
  /// Decodes `bytes` as exactly one CBOR item, reading them where they are.
  ///
  /// The caller bounds the size of `bytes`: ``CBORDecodingOptions/maxDepth`` bounds only the depth, and the decoded value can take up to about 110 times the input in memory, as measured on a 64-bit Apple platform. Each item is a 24-byte ``CBORValue``, so an array of one-byte integers takes about 24 times its input, and up to twice that when it grows past the room reserved for it. Each tag and each array or map that is not empty adds a heap allocation; a map of up to eight entries with an array, map or tag as a key adds an array of its key hashes, and a map of more than eight entries adds an index of its keys. A map of nine one-byte keys and values, the smallest that is indexed, takes 96 times its input, and 110 times with indefinite length, as its entries grow by doubling while they are read.
  ///
  /// - Parameters:
  ///   - bytes: The bytes of the one item to decode.
  ///   - options: How strictly to read the input.
  /// - Throws: Bytes left over after the item ends throw ``CBORError/trailingBytes`` rather than being ignored: a tail that one side drops and the other reads as a second item is how "what was signed" and "what was displayed" come apart. Each other ``CBORError`` case names one way the input can fail, except ``CBORError/notDeterministic`` and ``CBORError/unsupportedMapKey``, which only encoding and building values throw.
  @inlinable
  public init(
    decoding bytes: some ContiguousBytes,
    options: CBORDecodingOptions = CBORDecodingOptions()
  ) throws(CBORError) {
    self = try withBytes(of: bytes) { (buffer) throws(CBORError) in try Self.decode(buffer, options: options) }
  }

  /// The decoder behind ``init(decoding:options:)``.
  ///
  /// The initializer is inlined so that the caller's module specializes it for its type of bytes: called unspecialized from another module, it made the benchmark that decodes many small COSE maps take 1.6 times as long.
  @usableFromInline
  static func decode(_ buffer: UnsafeRawBufferPointer, options: CBORDecodingOptions) throws(CBORError) -> CBORValue {
    var decoder = CBORValueDecoder(data: buffer, options: options)
    let value = try decoder.decode()
    guard decoder.offset == buffer.count else { throw .trailingBytes }
    return value
  }
}

/// `body` over the bytes of `bytes`, passing on the typed error that `withUnsafeBytes` would widen to `any Error`.
@inlinable
func withBytes<T>(
  of bytes: some ContiguousBytes,
  _ body: (UnsafeRawBufferPointer) throws(CBORError) -> T
) throws(CBORError) -> T {
  var result: Result<T, CBORError>?
  bytes.withUnsafeBytes { buffer in result = Result { () throws(CBORError) in try body(buffer) } }
  return try result!.get()
}

/// `package` so that SerializationCBOR reads items with the same routines.
package struct CBORValueDecoder {
  package let data: UnsafeRawBufferPointer
  package let options: CBORDecodingOptions
  /// Invariant: `0 <= offset && offset <= data.count`.
  ///
  /// Every advance is guarded first, so `data.count - offset` never goes negative. Length checks are written against it, because `offset + length <= data.count` overflows on an attacker-chosen length near `Int.max`.
  package var offset = 0
  /// The number of items open around the next one.
  package var depth = 0
  /// What definite-length arrays and maps may still reserve before reading their elements, in bytes of input: an element takes at least one byte and a map entry two.
  ///
  /// It starts at the input's length, so input that decodes, read once, never runs it out, and input that fails has reserved room for at most one value per byte, however deep it nests. SerializationCBOR reads a key that is not text twice, so it can run the budget out on valid input; later containers then reserve less and grow as they read.
  private var reservationBudget: Int

  package init(data: UnsafeRawBufferPointer, options: CBORDecodingOptions) {
    self.data = data
    self.options = options
    reservationBudget = data.count
  }

  /// How many of `count` elements of at least `bytes` bytes each a container reserves before it reads them, taken from the budget.
  package mutating func reservation(for count: Int, bytesEach bytes: Int) -> Int {
    let reserved = Swift.min(count, Self.reservationLimit, reservationBudget / bytes)
    reservationBudget -= reserved * bytes
    return reserved
  }

  /// A long array or map reserves this many and grows from there as it reads, so input that fails inside one has not reserved for all it counts.
  private static var reservationLimit: Int { 16_384 }

  package mutating func decode() throws(CBORError) -> CBORValue {
    guard let value = try decodeOrBreak() else {
      throw .malformed("Break outside an indefinite-length item")
    }
    return value
  }

  /// Reads the next item with every check `decode()` makes, building only the keys of maps, which the duplicate check compares.
  package mutating func skip() throws(CBORError) {
    guard try skipOrBreak() else {
      throw .malformed("Break outside an indefinite-length item")
    }
  }

  /// `skip()`, or `false` for the break stop code.
  private mutating func skipOrBreak() throws(CBORError) -> Bool {
    guard offset < data.count else { throw .truncated }
    if data[offset] == 0xFF {
      offset += 1
      return false
    }
    guard depth < options.maxDepth else { throw .nestingTooDeep }
    depth += 1
    defer { depth -= 1 }

    let initialByte = data[offset]
    offset += 1
    let majorType = initialByte >> 5
    let info = initialByte & 0x1F

    switch majorType {
    case 0, 1:
      _ = try argument(info)
    case 2, 3:
      guard let count = try length(info) else {
        try forEachChunk(majorType: majorType) { _ in }
        break
      }
      let content = try take(count)
      if majorType == 3 { try validateText(content) }
    case 4:
      guard let count = try length(info) else {
        while try skipOrBreak() {}
        break
      }
      guard count <= data.count - offset else { throw .truncated }
      for _ in 0..<count {
        try skip()
      }
    case 5:
      // The value is read before the key is checked, as `map(_:)` does, so
      // input with both a bad value and a repeated key throws the same case.
      guard let count = try length(info) else {
        var keys = CBORMap()
        while let key = try decodeOrBreak() {
          try skip()
          try keys.appendUnchecked(key, .null)
        }
        break
      }
      guard count <= (data.count - offset) / 2 else { throw .truncated }
      // Sized as `map(_:)` sizes its entries, so the keys take one allocation.
      var keys = CBORMap(minimumCapacity: reservation(for: count, bytesEach: 2))
      for _ in 0..<count {
        let key = try decode()
        try skip()
        try keys.appendUnchecked(key, .null)
      }
    case 6:
      _ = try argument(info)
      try skip()
    default:
      _ = try simpleOrFloat(info)
    }
    return true
  }

  /// The next item, or `nil` for the break stop code.
  ///
  /// Only the loops over an indefinite-length array, map or string accept `nil`.
  private mutating func decodeOrBreak() throws(CBORError) -> CBORValue? {
    guard offset < data.count else { throw .truncated }
    if data[offset] == 0xFF {
      offset += 1
      return nil
    }
    guard depth < options.maxDepth else { throw .nestingTooDeep }
    depth += 1
    defer { depth -= 1 }

    let initialByte = data[offset]
    offset += 1
    let majorType = initialByte >> 5
    let info = initialByte & 0x1F

    switch majorType {
    case 0:
      return .unsigned(try argument(info))
    case 1:
      return .negative(try argument(info))
    case 2:
      return .bytes(try byteString(majorType: 2, info))
    case 3:
      return .text(try textString(info))
    case 4:
      return .array(try array(info))
    case 5:
      return .map(try map(info))
    case 6:
      let tag = try argument(info)
      return .tagged(tag, try decode())
    default:
      return try simpleOrFloat(info)
    }
  }

  private mutating func array(_ info: UInt8) throws(CBORError) -> [CBORValue] {
    guard let count = try length(info) else {
      var elements: [CBORValue] = []
      while let element = try decodeOrBreak() {
        elements.append(element)
      }
      return elements
    }
    // An element is at least one byte, so a count beyond the bytes that are
    // left can never be met. Checking first keeps the loop from running
    // towards an attacker-chosen count.
    guard count <= data.count - offset else { throw .truncated }
    var elements: [CBORValue] = []
    elements.reserveCapacity(reservation(for: count, bytesEach: 1))
    for _ in 0..<count {
      elements.append(try decode())
    }
    return elements
  }

  private mutating func map(_ info: UInt8) throws(CBORError) -> CBORMap {
    guard let count = try length(info) else {
      var map = CBORMap()
      while let key = try decodeOrBreak() {
        try map.appendUnchecked(key, try decode())
      }
      return map
    }
    // An entry is a key and a value, at least two bytes.
    guard count <= (data.count - offset) / 2 else { throw .truncated }
    var map = CBORMap(minimumCapacity: reservation(for: count, bytesEach: 2))
    for _ in 0..<count {
      let key = try decode()
      try map.appendUnchecked(key, try decode())
    }
    return map
  }

  @inline(__always)
  package mutating func argument(_ info: UInt8) throws(CBORError) -> UInt64 {
    switch info {
    case 0...23: UInt64(info)
    case 24: try readBigEndian(byteCount: 1)
    case 25: try readBigEndian(byteCount: 2)
    case 26: try readBigEndian(byteCount: 4)
    case 27: try readBigEndian(byteCount: 8)
    case 28...30: throw .malformed("Reserved additional information \(info)")
    default: throw .malformed("Indefinite length on an integer or a tag")
    }
  }

  @inline(__always)
  private mutating func readBigEndian(byteCount: Int) throws(CBORError) -> UInt64 {
    guard byteCount <= data.count - offset else { throw .truncated }
    let value: UInt64
    switch byteCount {
    case 1: value = UInt64(data[offset])
    case 2: value = UInt64(data.loadUnaligned(fromByteOffset: offset, as: UInt16.self).bigEndian)
    case 4: value = UInt64(data.loadUnaligned(fromByteOffset: offset, as: UInt32.self).bigEndian)
    default: value = data.loadUnaligned(fromByteOffset: offset, as: UInt64.self).bigEndian
    }
    offset += byteCount
    return value
  }

  /// The length of a string, array or map, or `nil` for indefinite length.
  package mutating func length(_ info: UInt8) throws(CBORError) -> Int? {
    if info == 31 {
      guard options.allowsIndefiniteLength else {
        throw .indefiniteLengthNotAllowed
      }
      return nil
    }
    guard let length = Int(exactly: try argument(info)) else {
      throw .truncated
    }
    return length
  }

  package mutating func take(_ count: Int) throws(CBORError) -> UnsafeRawBufferPointer {
    guard count <= data.count - offset else { throw .truncated }
    let result = UnsafeRawBufferPointer(rebasing: data[offset..<offset + count])
    offset += count
    return result
  }

  /// The content of a byte or text string; for indefinite length, the chunks (§3.2.3) joined.
  ///
  /// A text chunk is checked on its own, so a code point cannot span two chunks.
  private mutating func byteString(majorType: UInt8, _ info: UInt8) throws(CBORError) -> Data {
    guard let count = try length(info) else {
      return try chunks(majorType: majorType)
    }
    return Data(try take(count))
  }

  package mutating func textString(_ info: UInt8) throws(CBORError) -> String {
    guard let count = try length(info) else {
      return String(decoding: try chunks(majorType: 3), as: UTF8.self)
    }
    return try string(try take(count))
  }

  package mutating func chunks(majorType: UInt8) throws(CBORError) -> Data {
    var content = Data()
    try forEachChunk(majorType: majorType) { content.append(contentsOf: $0) }
    return content
  }

  private mutating func forEachChunk(
    majorType: UInt8,
    _ body: (UnsafeRawBufferPointer) -> Void
  ) throws(CBORError) {
    while offset < data.count, data[offset] != 0xFF {
      let head = data[offset]
      guard head >> 5 == majorType, head & 0x1F != 31 else {
        throw .malformed("Chunk of an indefinite-length string is not a definite string of its type")
      }
      offset += 1
      guard let chunkCount = Int(exactly: try argument(head & 0x1F)) else {
        throw .truncated
      }
      let chunk = try take(chunkCount)
      if majorType == 3 { try validateText(chunk) }
      body(chunk)
    }
    guard offset < data.count else { throw .truncated }
    offset += 1
  }

  /// Throws unless `bytes` is valid UTF-8, building a string only for text that is not ASCII.
  ///
  /// - Returns: Whether the text is ASCII.
  @discardableResult
  package func validateText(_ bytes: UnsafeRawBufferPointer) throws(CBORError) -> Bool {
    guard bytes.contains(where: { $0 >= 0x80 }) else { return true }
    _ = try string(bytes)
    return false
  }

  private func string(_ bytes: UnsafeRawBufferPointer) throws(CBORError) -> String {
    // Repair replaces every invalid sequence with U+FFFD, so the bytes survive
    // the round trip only if they were valid. `String(data:encoding:)` is not
    // used: it may drop a leading byte order mark.
    let text = String(decoding: bytes, as: UTF8.self)
    let utf8 = text.utf8
    guard utf8.count == bytes.count,
      utf8.withContiguousStorageIfAvailable({ equalBytes(UnsafeRawBufferPointer($0), bytes) }) ?? utf8.elementsEqual(bytes)
    else { throw .invalidUTF8 }
    return text
  }

  private mutating func simpleOrFloat(_ info: UInt8) throws(CBORError) -> CBORValue {
    switch info {
    case 0...19:
      return .simple(CBORSimpleValue(rawValue: info)!)
    case 20:
      return .bool(false)
    case 21:
      return .bool(true)
    case 22:
      return .null
    case 23:
      return .undefined
    case 24:
      guard offset < data.count else { throw .truncated }
      let value = data[offset]
      // §3.3: the two-byte form of 0...31 is a syntax error, not another
      // spelling of the one-byte form.
      guard value >= 32 else {
        throw .malformed("Simple value \(value) must use the one-byte form")
      }
      offset += 1
      return .simple(CBORSimpleValue(rawValue: value)!)
    case 25:
      return .float(Self.float(halfBits: UInt16(try readBigEndian(byteCount: 2))))
    case 26:
      return .float(Float(bitPattern: UInt32(try readBigEndian(byteCount: 4))))
    case 27:
      return .double(Double(bitPattern: try readBigEndian(byteCount: 8)))
    default:
      throw .malformed("Reserved additional information \(info)")
    }
  }

  /// Appendix D.
  ///
  /// Every binary16 value is a binary32 value, so nothing rounds; a NaN keeps its payload.
  package static func float(halfBits half: UInt16) -> Float {
    let sign = UInt32(half >> 15) << 31
    let exponent = UInt32(half >> 10) & 0x1F
    let mantissa = UInt32(half) & 0x3FF
    switch exponent {
    case 0:
      let magnitude = Float(mantissa) * 0x1p-24
      return sign == 0 ? magnitude : -magnitude
    case 31:
      return Float(bitPattern: sign | 0x7F80_0000 | mantissa << 13)
    default:
      return Float(bitPattern: sign | (exponent + 112) << 23 | mantissa << 13)
    }
  }
}
