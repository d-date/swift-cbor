#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

public enum CBORError: Error {
  case invalidFormat(String)
  case unsupportedType(String)
  case insufficientData
  case invalidUTF8String
}

/// How strictly ``CBORValue/init(decoding:options:)`` reads its input.
///
/// Well-formedness (RFC 8949 §3, Appendix F) is always required, and so are
/// the validity checks of §5.3: text strings must be valid UTF-8 and a map
/// must not repeat a key.
///
/// The options narrow nothing else: half-precision floats, every tag and
/// simple values 0–19 are still read. A protocol that forbids them checks the
/// decoded value.
public struct CBORDecodingOptions: Hashable, Sendable {
  /// The deepest nesting accepted, counting the top-level item as 1.
  ///
  /// Decoding, comparing and releasing a value recurse once per level, and one
  /// level of nesting costs the sender a single byte (`81 81 81 …`), so an
  /// unbounded depth is a stack overflow on input of the attacker's choosing.
  public var maxDepth: Int

  /// Whether indefinite-length strings, arrays and maps (§3.2) are read.
  /// Protocols that require deterministic encoding (§4.2.1) turn this off.
  public var allowsIndefiniteLength: Bool

  /// A depth that real documents stay far below (COSE, CWT and mdoc nest under
  /// ten levels) and that a 512 KB thread stack, the size of a Dispatch worker
  /// thread's, still decodes.
  public static let defaultMaxDepth = 64

  public init(maxDepth: Int = defaultMaxDepth, allowsIndefiniteLength: Bool = true) {
    self.maxDepth = maxDepth
    self.allowsIndefiniteLength = allowsIndefiniteLength
  }
}

extension CBORValue {
  /// Decodes `data` as exactly one CBOR item, with default options.
  ///
  /// Bytes left over after the item ends are an error rather than something to
  /// ignore: a tail that one side drops and the other reads as a second item
  /// is how "what was signed" and "what was displayed" come apart.
  public init(decoding data: Data) throws(CBORError) {
    try self.init(decoding: data, options: CBORDecodingOptions())
  }

  public init(decoding data: Data, options: CBORDecodingOptions) throws(CBORError) {
    self = try Self.decode(data, options: options)
  }

  /// Decodes `bytes` as exactly one CBOR item, reading them where they are.
  public init(
    decoding bytes: some ContiguousBytes,
    options: CBORDecodingOptions = CBORDecodingOptions()
  ) throws(CBORError) {
    self = try Self.decode(bytes, options: options)
  }

  private static func decode(
    _ bytes: some ContiguousBytes,
    options: CBORDecodingOptions
  ) throws(CBORError) -> CBORValue {
    var failure: CBORError?
    let value: CBORValue? = bytes.withUnsafeBytes { buffer in
      var decoder = CBORValueDecoder(data: buffer, options: options)
      do throws(CBORError) {
        let value = try decoder.decode()
        guard decoder.offset == buffer.count else {
          throw .invalidFormat(
            "Trailing bytes after the top-level item: \(buffer.count - decoder.offset) unread"
          )
        }
        return value
      } catch {
        failure = error
        return nil
      }
    }
    guard let value else { throw failure! }
    return value
  }
}

/// `package` so that SerializationCBOR reads items with the same routines.
package struct CBORValueDecoder {
  package let data: UnsafeRawBufferPointer
  package let options: CBORDecodingOptions
  /// Invariant: `0 <= offset && offset <= data.count`. Every advance is guarded
  /// first, so `data.count - offset` never goes negative. Length checks are
  /// written against it, because `offset + length <= data.count` overflows on
  /// an attacker-chosen length near `Int.max`.
  package var offset = 0
  /// The number of items open around the next one.
  package var depth = 0

  package init(data: UnsafeRawBufferPointer, options: CBORDecodingOptions) {
    self.data = data
    self.options = options
  }

  package mutating func decode() throws(CBORError) -> CBORValue {
    guard let value = try decodeOrBreak() else {
      throw .invalidFormat("Break outside an indefinite-length item")
    }
    return value
  }

  /// Reads the next item with every check `decode()` makes, building only the
  /// keys of maps, which the duplicate check compares.
  package mutating func skip() throws(CBORError) {
    guard try skipOrBreak() else {
      throw .invalidFormat("Break outside an indefinite-length item")
    }
  }

  /// `skip()`, or `false` for the break stop code.
  private mutating func skipOrBreak() throws(CBORError) -> Bool {
    guard offset < data.count else { throw .insufficientData }
    if data[offset] == 0xFF {
      offset += 1
      return false
    }
    guard depth < options.maxDepth else { throw .invalidFormat("Nesting too deep") }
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
      guard count <= data.count - offset else { throw .insufficientData }
      for _ in 0..<count {
        try skip()
      }
    case 5:
      var keys = CBORMap()
      guard let count = try length(info) else {
        while let key = try decodeOrBreak() {
          try keys.appendUnchecked(key, .null)
          try skip()
        }
        break
      }
      guard count <= (data.count - offset) / 2 else { throw .insufficientData }
      for _ in 0..<count {
        try keys.appendUnchecked(try decode(), .null)
        try skip()
      }
    case 6:
      _ = try argument(info)
      try skip()
    default:
      _ = try simpleOrFloat(info)
    }
    return true
  }

  /// The next item, or `nil` for the break stop code. Only the loops over an
  /// indefinite-length array, map or string accept `nil`.
  private mutating func decodeOrBreak() throws(CBORError) -> CBORValue? {
    guard offset < data.count else { throw .insufficientData }
    if data[offset] == 0xFF {
      offset += 1
      return nil
    }
    guard depth < options.maxDepth else { throw .invalidFormat("Nesting too deep") }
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
    guard count <= data.count - offset else { throw .insufficientData }
    var elements: [CBORValue] = []
    elements.reserveCapacity(Swift.min(count, Self.reservationLimit))
    for _ in 0..<count {
      elements.append(try decode())
    }
    return elements
  }

  /// Every nesting level could otherwise reserve for all the bytes left, so
  /// 64 levels over a few megabytes would ask for gigabytes up front.
  private static var reservationLimit: Int { 16_384 }

  private mutating func map(_ info: UInt8) throws(CBORError) -> CBORMap {
    guard let count = try length(info) else {
      var map = CBORMap()
      while let key = try decodeOrBreak() {
        try map.appendUnchecked(key, try decode())
      }
      return map
    }
    // An entry is a key and a value, at least two bytes.
    guard count <= (data.count - offset) / 2 else { throw .insufficientData }
    var map = CBORMap(minimumCapacity: Swift.min(count, Self.reservationLimit))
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
    case 28...30: throw .invalidFormat("Reserved additional information \(info)")
    default: throw .invalidFormat("Additional information 31 is not valid here")
    }
  }

  @inline(__always)
  private mutating func readBigEndian(byteCount: Int) throws(CBORError) -> UInt64 {
    guard byteCount <= data.count - offset else { throw .insufficientData }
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
        throw .invalidFormat("Indefinite length is not accepted")
      }
      return nil
    }
    guard let length = Int(exactly: try argument(info)) else {
      throw .invalidFormat("Length too large")
    }
    return length
  }

  package mutating func take(_ count: Int) throws(CBORError) -> UnsafeRawBufferPointer {
    guard count <= data.count - offset else { throw .insufficientData }
    let result = UnsafeRawBufferPointer(rebasing: data[offset..<offset + count])
    offset += count
    return result
  }

  /// The content of a byte or text string; for indefinite length, the chunks
  /// (§3.2.3) joined. A text chunk is checked on its own, so a code point
  /// cannot span two chunks.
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
        throw .invalidFormat("Chunk of an indefinite-length string is not a definite string of its type")
      }
      offset += 1
      guard let chunkCount = Int(exactly: try argument(head & 0x1F)) else {
        throw .invalidFormat("Length too large")
      }
      let chunk = try take(chunkCount)
      if majorType == 3 { try validateText(chunk) }
      body(chunk)
    }
    guard offset < data.count else { throw .insufficientData }
    offset += 1
  }

  /// Throws unless `bytes` is valid UTF-8, building a string only for text that is not ASCII.
  /// Returns whether the text is ASCII.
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
    else { throw .invalidUTF8String }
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
      guard offset < data.count else { throw .insufficientData }
      let value = data[offset]
      // §3.3: the two-byte form of 0...31 is a syntax error, not another
      // spelling of the one-byte form.
      guard value >= 32 else {
        throw .invalidFormat("Simple value \(value) must use the one-byte form")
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
      throw .invalidFormat("Reserved additional information \(info)")
    }
  }

  /// Appendix D. Every binary16 value is a binary32 value, so nothing rounds;
  /// a NaN keeps its payload.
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
