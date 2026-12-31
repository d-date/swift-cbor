#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

extension CBORValue {
  /// The item with definite lengths and the shortest argument encodings, map
  /// entries in the order the map holds them, `.float` in 4 bytes and
  /// `.double` in 8.
  public var encoded: Data {
    var output = Data()
    // Only the deterministic mode throws.
    try! write(to: &output, deterministic: false)
    return output
  }

  /// The item in Core Deterministic Encoding (RFC 8949 §4.2.1): shortest
  /// arguments, floating-point numbers in the shortest of 2, 4 and 8 bytes
  /// that keeps the value, and the keys of every map sorted by the bytewise
  /// lexicographic order of their own deterministic encodings.
  ///
  /// Throws if a `.raw` item is not itself in this form, or does not decode
  /// under the default ``CBORDecodingOptions``.
  public func deterministicEncoding() throws(CBORError) -> Data {
    var output = Data()
    try write(to: &output, deterministic: true)
    return output
  }

  private func write(to output: inout Data, deterministic: Bool) throws(CBORError) {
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
        try element.write(to: &output, deterministic: deterministic)
      }
    case .map(let map):
      Self.writeHead(majorType: 5, argument: UInt64(map.count), to: &output)
      if deterministic {
        var pairs: [(key: Data, entry: Data)] = []
        for entry in map {
          var key = Data()
          try entry.key.write(to: &key, deterministic: true)
          var encoded = key
          try entry.value.write(to: &encoded, deterministic: true)
          pairs.append((key, encoded))
        }
        pairs.sort { $0.key.lexicographicallyPrecedes($1.key) }
        for pair in pairs {
          output.append(pair.entry)
        }
      } else {
        for entry in map {
          try entry.key.write(to: &output, deterministic: false)
          try entry.value.write(to: &output, deterministic: false)
        }
      }
    case .tagged(let tag, let value):
      Self.writeHead(majorType: 6, argument: tag, to: &output)
      try value.write(to: &output, deterministic: deterministic)
    case .simple(let value):
      Self.writeHead(majorType: 7, argument: UInt64(value.rawValue), to: &output)
    case .bool(let value):
      output.append(value ? 0xF5 : 0xF4)
    case .null:
      output.append(0xF6)
    case .undefined:
      output.append(0xF7)
    case .float(let value):
      deterministic ? Self.writeShortest(value, to: &output) : Self.writeSingle(value, to: &output)
    case .double(let value):
      if !deterministic {
        output.append(0xFB)
        Self.append(value.bitPattern, to: &output)
      } else if let narrow = Self.single(exactly: value) {
        Self.writeShortest(narrow, to: &output)
      } else {
        output.append(0xFB)
        Self.append(value.bitPattern, to: &output)
      }
    case .raw(let value):
      if deterministic {
        let item = try CBORValue(decoding: value)
        guard try item.deterministicEncoding() == value else {
          throw .invalidFormat("Raw item is not in deterministic encoding")
        }
      }
      output.append(value)
    }
  }

  private static func writeSingle(_ value: Float, to output: inout Data) {
    output.append(0xFA)
    append(value.bitPattern, to: &output)
  }

  private static func writeShortest(_ value: Float, to output: inout Data) {
    if let half = halfBits(of: value) {
      output.append(0xF9)
      append(half, to: &output)
    } else {
      writeSingle(value, to: &output)
    }
  }

  /// The binary32 with exactly the value of `value` (NaN payload included), or
  /// `nil` if there is none. A NaN is narrowed by its bits, because converting
  /// a signaling NaN through `Float(_:)` quiets it.
  private static func single(exactly value: Double) -> Float? {
    guard value.isNaN else {
      let narrow = Float(value)
      return Double(narrow).bitPattern == value.bitPattern ? narrow : nil
    }
    let bits = value.bitPattern
    guard bits & 0x1FFF_FFFF == 0 else { return nil }
    let sign = UInt32(bits >> 63) << 31
    return Float(bitPattern: sign | 0x7F80_0000 | UInt32(truncatingIfNeeded: bits >> 29) & 0x7F_FFFF)
  }

  /// The binary16 with exactly the value of `value` (NaN payload included), or
  /// `nil` if there is none.
  private static func halfBits(of value: Float) -> UInt16? {
    let bits = value.bitPattern
    let sign = UInt16(bits >> 31) << 15
    let exponent = Int(bits >> 23) & 0xFF
    let mantissa = bits & 0x7F_FFFF
    switch exponent {
    case 0xFF:
      guard mantissa & 0x1FFF == 0 else { return nil }
      return sign | 0x7C00 | UInt16(mantissa >> 13)
    case 0:
      return mantissa == 0 ? sign : nil
    default:
      let power = exponent - 127
      if power >= -14 {
        guard power <= 15, mantissa & 0x1FFF == 0 else { return nil }
        return sign | UInt16(power + 15) << 10 | UInt16(mantissa >> 13)
      }
      // A binary16 subnormal is a multiple of 2^-24.
      guard power >= -24 else { return nil }
      let significand = 1 << 23 | mantissa
      let shift = UInt32(-power - 1)
      guard significand & (1 << shift - 1) == 0 else { return nil }
      return sign | UInt16(significand >> shift)
    }
  }

  private static func append<T: FixedWidthInteger>(_ value: T, to output: inout Data) {
    withUnsafeBytes(of: value.bigEndian) { output.append(contentsOf: $0) }
  }

  private static func writeHead(majorType: UInt8, argument: UInt64, to output: inout Data) {
    let type = majorType << 5
    if argument < 24 {
      output.append(type | UInt8(argument))
    } else if argument <= UInt8.max {
      output.append(contentsOf: [type | 24, UInt8(argument)])
    } else if argument <= UInt16.max {
      output.append(type | 25)
      append(UInt16(argument), to: &output)
    } else if argument <= UInt32.max {
      output.append(type | 26)
      append(UInt32(argument), to: &output)
    } else {
      output.append(type | 27)
      append(argument, to: &output)
    }
  }
}
