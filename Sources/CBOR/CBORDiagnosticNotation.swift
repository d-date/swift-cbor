#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

extension CBORValue: CustomStringConvertible {
  /// The value in the diagnostic notation of RFC 8949 §8, such as
  /// `{1: h'01ff', "a": [2.5, null]}`.
  ///
  /// The notation is for people, to read in logs and test failures. It does
  /// not round-trip every value: it shows neither indefinite lengths nor the
  /// width of a float. A minor release may change the text, but it stays valid
  /// diagnostic notation of the value.
  ///
  /// - Integers are decimal, `-18446744073709551616` included.
  /// - Byte strings are lowercase hex, `h'0102ff'`.
  /// - Text is in double quotes. `"` and `\` print as `\"` and `\\`, the
  ///   controls that JSON gives a short escape as `\b`, `\f`, `\n`, `\r` and
  ///   `\t`, and every other scalar outside printable ASCII as `\u` and four
  ///   lowercase hex digits, a surrogate pair above U+FFFF: `"\u00fc"`,
  ///   `"\ud800\udd51"`. The text is therefore ASCII and exact, and safe to
  ///   write to a log or a terminal: no control or bidirectional character
  ///   reaches it.
  /// - A float is the shortest decimal that reads back as the same `Double`,
  ///   a `.float` converted to `Double` first, and always reads as a float:
  ///   `1.0`, `1.0e+300`, `5.960464477539063e-8`, `-0.0`. Infinities are
  ///   `Infinity` and `-Infinity`, and every NaN is `NaN`.
  /// - Arrays are `[1, [2, 3]]`, maps `{1: 2, "a": [3]}` in the order the map
  ///   holds its entries, tags `24(h'6449455446')`, and simple values `false`,
  ///   `true`, `null`, `undefined` and `simple(16)`.
  /// - A `.raw` item prints as the item it holds, as ``CBORRawItem/description``
  ///   does.
  ///
  /// O(n) in the encoded size: it encodes the value as ``encoded`` does, with
  /// the same recursion, and reads the bytes back without recursion.
  public var description: String {
    DiagnosticWriter.notation(of: encoded)
  }
}

extension CBORMap: CustomStringConvertible {
  /// The map in diagnostic notation, as ``CBORValue/description`` writes a
  /// `.map`: `{1: 2, "a": [3]}`, entries in the order the map holds them.
  public var description: String {
    CBORValue.map(self).description
  }
}

extension CBORSimpleValue: CustomStringConvertible {
  /// The simple value in diagnostic notation: `simple(16)`.
  public var description: String {
    "simple(\(rawValue))"
  }
}

extension CBORRawItem: CustomStringConvertible {
  /// The item the bytes hold, in diagnostic notation, as
  /// ``CBORValue/description`` writes it: indefinite lengths print as definite
  /// ones, and neither the width of a head nor that of a float is shown.
  ///
  /// The bytes are read without recursion, so an item prints in full at any
  /// depth, one that nests deeper than ``CBORDecodingOptions/defaultMaxDepth``
  /// included. O(n) in the size of the bytes.
  public var description: String {
    DiagnosticWriter.notation(of: bytes)
  }
}

/// Writes diagnostic notation as it reads encoded bytes. The arrays, maps and
/// tags open around the next item are kept in `open` rather than on the call
/// stack, so the depth of the item costs no stack.
private struct DiagnosticWriter {
  private struct Container {
    /// `]`, `}` or `)`.
    let close: UInt8
    let isMap: Bool
    /// The items it holds, a map's keys and values counted apart; `nil` for
    /// indefinite length, which a break ends.
    let count: Int?
    var written = 0
  }

  /// The notation so far, all of it ASCII.
  private var output: [UInt8] = []
  private var open: [Container] = []

  private static let hexDigits = Array("0123456789abcdef".utf8)

  /// The notation of the one well-formed item that `bytes` holds.
  static func notation(of bytes: Data) -> String {
    bytes.withUnsafeBytes { buffer in
      var writer = DiagnosticWriter()
      var decoder = CBORValueDecoder(data: buffer, options: CBORDecodingOptions())
      // Only bytes that are not one well-formed item throw, and `encoded` and
      // `CBORRawItem` hold one.
      try! writer.writeItem(from: &decoder)
      return String(decoding: writer.output, as: UTF8.self)
    }
  }

  private mutating func writeItem(from decoder: inout CBORValueDecoder) throws(CBORError) {
    repeat {
      let initialByte = decoder.data[decoder.offset]
      decoder.offset += 1
      if initialByte == 0xFF {
        // The break that ends an indefinite-length array or map.
        output.append(open.removeLast().close)
      } else {
        writeSeparator()
        if try write(initialByte, from: &decoder) { continue }
      }
      // An item has ended: count it in its container, and close each
      // container that it completes.
      while let last = open.indices.last {
        open[last].written += 1
        guard open[last].written == open[last].count else { break }
        output.append(open.removeLast().close)
      }
    } while !open.isEmpty
  }

  private mutating func writeSeparator() {
    guard let container = open.last, container.written > 0 else { return }
    append(container.isMap && container.written % 2 == 1 ? ": " : ", ")
  }

  /// Writes the item that starts with `initialByte`, or only its opening if it
  /// is an array, map or tag that holds items. Returns whether it opened one.
  private mutating func write(_ initialByte: UInt8, from decoder: inout CBORValueDecoder) throws(CBORError) -> Bool {
    let majorType = initialByte >> 5
    let info = initialByte & 0x1F
    switch majorType {
    case 0:
      append(String(try decoder.argument(info)))
    case 1:
      // -1 - n, whose magnitude n + 1 is 2^64 for the largest n.
      let n = try decoder.argument(info)
      append(n == .max ? "-18446744073709551616" : "-\(n + 1)")
    case 2:
      append("h'")
      if let count = try decoder.length(info) {
        for byte in try decoder.take(count) { appendHex(byte) }
      } else {
        for byte in try decoder.chunks(majorType: 2) { appendHex(byte) }
      }
      append("'")
    case 3:
      appendText(try decoder.textString(info))
    case 4, 5:
      let isMap = majorType == 5
      let count = try decoder.length(info).map { isMap ? $0 * 2 : $0 }
      append(isMap ? "{" : "[")
      let close = UInt8(ascii: isMap ? "}" : "]")
      guard count == 0 else {
        open.append(Container(close: close, isMap: isMap, count: count))
        return true
      }
      output.append(close)
    case 6:
      append("\(try decoder.argument(info))(")
      open.append(Container(close: UInt8(ascii: ")"), isMap: false, count: 1))
      return true
    default:
      let argument = try decoder.argument(info)
      switch info {
      case 20: append("false")
      case 21: append("true")
      case 22: append("null")
      case 23: append("undefined")
      case 25: appendFloat(Double(CBORValueDecoder.float(halfBits: UInt16(argument))))
      case 26: appendFloat(Double(Float(bitPattern: UInt32(argument))))
      case 27: appendFloat(Double(bitPattern: argument))
      default: append("simple(\(argument))")
      }
    }
    return false
  }

  private mutating func append(_ text: some StringProtocol) {
    output.append(contentsOf: text.utf8)
  }

  private mutating func appendHex(_ byte: UInt8) {
    output.append(Self.hexDigits[Int(byte >> 4)])
    output.append(Self.hexDigits[Int(byte & 0xF)])
  }

  private mutating func appendText(_ text: String) {
    append("\"")
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": append(#"\""#)
      case "\\": append(#"\\"#)
      case "\u{08}": append(#"\b"#)
      case "\u{0C}": append(#"\f"#)
      case "\n": append(#"\n"#)
      case "\r": append(#"\r"#)
      case "\t": append(#"\t"#)
      case " "..."~": output.append(UInt8(scalar.value))
      case "\u{10000}"...:
        let offset = scalar.value - 0x1_0000
        appendEscape(0xD800 + (offset >> 10))
        appendEscape(0xDC00 + (offset & 0x3FF))
      default:
        // The other C0 controls, U+007F and the rest of the BMP.
        appendEscape(scalar.value)
      }
    }
    append("\"")
  }

  /// `\u` and the four hex digits of a UTF-16 code unit.
  private mutating func appendEscape(_ unit: UInt32) {
    append(#"\u"#)
    appendHex(UInt8(unit >> 8))
    appendHex(UInt8(unit & 0xFF))
  }

  /// Swift's `description` is the shortest decimal that reads back as `value`;
  /// it is respelled to read as a float, `1e+300` as `1.0e+300`, and without
  /// the exponent's leading zeros, `5.960464477539063e-08` as `…e-8`.
  private mutating func appendFloat(_ value: Double) {
    guard value.isFinite else {
      append(value.isNaN ? "NaN" : value < 0 ? "-Infinity" : "Infinity")
      return
    }
    let text = value.description
    let exponent = text.firstIndex(of: "e") ?? text.endIndex
    let significand = text[..<exponent]
    append(significand)
    if !significand.contains(".") { append(".0") }
    guard exponent < text.endIndex else { return }
    // Swift always writes the exponent's sign.
    let sign = text.index(after: exponent)
    append(text[exponent...sign])
    append(text[text.index(after: sign)...].drop { $0 == "0" })
  }
}
