import Foundation

public enum CBORError: Error {
  case invalidFormat(String)
  case unsupportedType(String)
  case insufficientData
  case invalidUTF8String
}

extension CBORValue {
  /// Decodes `data` as exactly one CBOR item.
  ///
  /// `data` must be that item and nothing else. Bytes left over after the item
  /// ends are an error rather than something to ignore: this decoder is the
  /// input parser of an mdoc verifier, and the bytes it is handed are read by
  /// the peer's implementation as well. A tail that one side drops and the
  /// other reads as a second item is exactly how "what was signed" and "what
  /// was displayed" come apart, and every caller here frames its own input, so
  /// an unread tail is a framing bug rather than slack to be tolerated.
  public init(decoding data: Data) throws(CBORError) {
    var decoder = CBORValueDecoder(data: data)
    let value = try decoder.decode()
    // `decoder.offset` is zero-based even when `data` is a slice, because the
    // decoder re-bases in its initialiser. Compare against the count, not the
    // slice's `endIndex`.
    guard decoder.offset == data.count else {
      throw .invalidFormat(
        "Trailing bytes after the top-level item: \(data.count - decoder.offset) unread"
      )
    }
    self = value
  }

  /// The item with definite lengths and the shortest argument encodings, map
  /// entries in the order the map holds them.
  public var encoded: Data {
    var output = Data()
    write(to: &output)
    return output
  }

  private func write(to output: inout Data) {
    switch self {
    case .unsigned(let value):
      Self.writeHead(majorType: 0, argument: value, to: &output)
    case .negative(let n):
      Self.writeHead(majorType: 1, argument: n, to: &output)
    case .bytes(let value):
      Self.writeHead(majorType: 2, argument: UInt64(value.count), to: &output)
      output.append(value)
    case .text(let value):
      let utf8 = Data(value.utf8)
      Self.writeHead(majorType: 3, argument: UInt64(utf8.count), to: &output)
      output.append(utf8)
    case .array(let elements):
      Self.writeHead(majorType: 4, argument: UInt64(elements.count), to: &output)
      for element in elements {
        element.write(to: &output)
      }
    case .map(let map):
      Self.writeHead(majorType: 5, argument: UInt64(map.count), to: &output)
      for entry in map {
        entry.key.write(to: &output)
        entry.value.write(to: &output)
      }
    case .tagged(let tag, let value):
      Self.writeHead(majorType: 6, argument: tag, to: &output)
      value.write(to: &output)
    case .simple(let value):
      // RFC 8949 §3.3: 24...31 have no encoding. 20...23 are false, true, null
      // and undefined, which the one-byte form spells correctly anyway.
      precondition(!(24...31).contains(value), "Simple value \(value) cannot be encoded")
      Self.writeHead(majorType: 7, argument: UInt64(value), to: &output)
    case .bool(let value):
      output.append(value ? 0xF5 : 0xF4)
    case .null:
      output.append(0xF6)
    case .undefined:
      output.append(0xF7)
    case .float(let value):
      output.append(0xFA)
      withUnsafeBytes(of: value.bitPattern.bigEndian) { output.append(contentsOf: $0) }
    case .double(let value):
      output.append(0xFB)
      withUnsafeBytes(of: value.bitPattern.bigEndian) { output.append(contentsOf: $0) }
    case .raw(let value):
      output.append(value)
    }
  }

  private static func writeHead(majorType: UInt8, argument: UInt64, to output: inout Data) {
    let type = majorType << 5
    if argument < 24 {
      output.append(type | UInt8(argument))
    } else if argument <= UInt8.max {
      output.append(contentsOf: [type | 24, UInt8(argument)])
    } else if argument <= UInt16.max {
      output.append(type | 25)
      withUnsafeBytes(of: UInt16(argument).bigEndian) { output.append(contentsOf: $0) }
    } else if argument <= UInt32.max {
      output.append(type | 26)
      withUnsafeBytes(of: UInt32(argument).bigEndian) { output.append(contentsOf: $0) }
    } else {
      output.append(type | 27)
      withUnsafeBytes(of: argument.bigEndian) { output.append(contentsOf: $0) }
    }
  }
}

private struct CBORValueDecoder {
  let data: Data
  /// Invariant: `0 <= offset && offset <= data.count`. Every advance is guarded
  /// first, so `data.count - offset` is the number of bytes that are left and
  /// never goes negative. The length checks below rely on that: written the
  /// other way round, as `offset + length <= data.count`, the addition
  /// overflows on an attacker-chosen length near `Int.max` and Swift traps —
  /// the process dies instead of the item being rejected.
  var offset: Int = 0

  /// The decoder recurses once per nesting level, and a nested head costs the
  /// sender one byte — `81 81 81 …` is a chain of one-element arrays. Left
  /// unbounded that is a stack overflow, which is a `SIGBUS` and takes the
  /// process down just as surely as the overflow above. Measured on a 512 KB
  /// stack, the size a Dispatch worker thread gets, a nested map dies between
  /// 50 and 100 levels, so the ceiling has to sit well below that.
  ///
  /// ISO/IEC 18013-5 structures nest under ten deep, and the embedded CBOR
  /// behind a tag 24 byte string does not add to this count because callers
  /// decode it with a fresh decoder. 32 is therefore several times what any
  /// real document needs.
  static let maxNestingDepth = 32
  private var depth = 0

  init(data: Data) {
    // `Data` indices are absolute, so a slice — `payload.dropFirst()`, or
    // anything that came out of a `Collection` operation — starts at its own
    // `startIndex` rather than at zero, and `data[offset]` on it reads out of
    // bounds and traps. Re-base once here and let every offset below stay a
    // plain zero-based index.
    self.data = data.startIndex == 0 ? data : Data(data)
  }

  mutating func decode() throws(CBORError) -> CBORValue {
    guard depth < Self.maxNestingDepth else {
      throw .invalidFormat("Nesting too deep")
    }
    depth += 1
    defer { depth -= 1 }

    guard offset < data.count else {
      throw .insufficientData
    }

    let initialByte = data[offset]
    let majorType = initialByte >> 5
    let additionalInfo = initialByte & 0x1F

    offset += 1

    switch majorType {
    case 0:
      return .unsigned(try decodeArgument(additionalInfo: additionalInfo))
    case 1:
      let n = try decodeArgument(additionalInfo: additionalInfo)
      // Below `Int64.min` was refused before the value became typed; it still is.
      guard n <= UInt64(Int64.max) else {
        throw .invalidFormat("Negative integer value too large")
      }
      return .negative(n)
    case 2:
      return .bytes(try take(decodeLength(additionalInfo: additionalInfo)))
    case 3:
      let bytes = try take(decodeLength(additionalInfo: additionalInfo))
      guard let text = String(data: bytes, encoding: .utf8) else {
        throw .invalidUTF8String
      }
      return .text(text)
    case 4:
      let length = try decodeLength(additionalInfo: additionalInfo)
      // An element is at least one byte, so a count larger than the bytes that
      // are left can never be satisfied. Rejecting it up front also keeps the
      // loop from running towards an attacker-chosen count.
      guard length <= data.count - offset else {
        throw .invalidFormat("Array length too large")
      }
      var elements: [CBORValue] = []
      for _ in 0..<length {
        elements.append(try decode())
      }
      return .array(elements)
    case 5:
      let length = try decodeLength(additionalInfo: additionalInfo)
      // Same reasoning as the array above, except that an entry is a key and a
      // value, so it costs at least two bytes.
      guard length <= (data.count - offset) / 2 else {
        throw .invalidFormat("Map length too large")
      }
      var map = CBORMap()
      for _ in 0..<length {
        try map.append(try decode(), try decode())
      }
      return .map(map)
    case 6:
      let tag = try decodeArgument(additionalInfo: additionalInfo)
      return .tagged(tag, try decode())
    default:
      return try decodeSimpleOrFloat(additionalInfo: additionalInfo)
    }
  }

  private mutating func decodeArgument(additionalInfo: UInt8) throws(CBORError) -> UInt64 {
    switch additionalInfo {
    case 0...23:
      return UInt64(additionalInfo)
    case 24:
      return try readBigEndian(byteCount: 1)
    case 25:
      return try readBigEndian(byteCount: 2)
    case 26:
      return try readBigEndian(byteCount: 4)
    case 27:
      return try readBigEndian(byteCount: 8)
    default:
      throw .invalidFormat("Invalid additional info for integer: \(additionalInfo)")
    }
  }

  private mutating func readBigEndian(byteCount: Int) throws(CBORError) -> UInt64 {
    guard byteCount <= data.count - offset else { throw .insufficientData }
    var value: UInt64 = 0
    for byte in data[offset..<offset + byteCount] {
      value = value << 8 | UInt64(byte)
    }
    offset += byteCount
    return value
  }

  /// The argument of a byte string, text string, array or map head.
  ///
  /// Indefinite length (additional info 31) is rejected outright. ISO/IEC
  /// 18013-5 requires deterministic encoding (RFC 8949 §4.2), which has no
  /// indefinite-length form, and the chunked forms would have to be terminated
  /// by a break byte this decoder has no way to require.
  ///
  /// This is not a deterministic-encoding check: non-shortest arguments
  /// (`18 01` for `1`) and unsorted map keys are still accepted, because
  /// a verifier digests the bytes as received, so a non-preferred encoding
  /// cannot move a signature.
  private mutating func decodeLength(additionalInfo: UInt8) throws(CBORError) -> Int {
    guard additionalInfo != 31 else {
      throw .invalidFormat("Indefinite length is not accepted")
    }
    let length = try decodeArgument(additionalInfo: additionalInfo)
    guard let length = Int(exactly: length) else {
      throw .invalidFormat("Length too large")
    }
    return length
  }

  private mutating func take(_ count: Int) throws(CBORError) -> Data {
    guard count <= data.count - offset else {
      throw .insufficientData
    }
    let result = data.subdata(in: offset..<offset + count)
    offset += count
    return result
  }

  private mutating func decodeSimpleOrFloat(additionalInfo: UInt8) throws(CBORError) -> CBORValue {
    switch additionalInfo {
    case 20:
      return .bool(false)
    case 21:
      return .bool(true)
    case 22:
      return .null
    case 23:
      // RFC 8949 §3.3 makes `undefined` a value of its own, not a second
      // spelling of `null`. Nothing in ISO/IEC 18013-5 writes it, which is
      // exactly why reading one should not look like reading the value that is.
      return .undefined
    case 24:
      guard offset < data.count else { throw .insufficientData }
      let simpleValue = data[offset]
      // RFC 8949 §3.3: simple values below 32 have a one-byte form, and the
      // two-byte form of them is a syntax error rather than a second spelling
      // of the same value — `F8 14` is not another way to write `false`.
      guard simpleValue >= 32 else {
        throw .invalidFormat("Simple value \(simpleValue) must use the one-byte form")
      }
      offset += 1
      return .simple(simpleValue)
    case 25:
      throw .unsupportedType("Half-precision float not supported")
    case 26:
      return .float(Float(bitPattern: UInt32(try readBigEndian(byteCount: 4))))
    case 27:
      return .double(Double(bitPattern: try readBigEndian(byteCount: 8)))
    default:
      throw .invalidFormat("Invalid simple value or float: \(additionalInfo)")
    }
  }
}
