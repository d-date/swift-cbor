import Foundation
import Testing

@testable import CBOR

/// RFC 8949 Appendix A, Table 6, row by row.
@Suite struct RFC8949AppendixATests {
  /// Which encoders produce the row's bytes from its value.
  enum Encoding {
    /// `encoded`, `preferredEncoding` and `deterministicEncoding()`.
    case both
    /// `encoded` only: the row spells a float wider than it needs.
    case wide
    /// `preferredEncoding` and `deterministicEncoding()`: the row holds a
    /// half-precision float.
    case shortest
    /// None of them: the row is indefinite-length.
    case decodeOnly
  }

  struct Row: CustomTestStringConvertible {
    let hex: String
    let value: CBORValue
    let encoding: Encoding
    /// What ``CBORValue/description`` prints; the row's diagnostic column
    /// unless a comment says otherwise.
    let diagnostic: String
    var testDescription: String { hex }

    init(_ hex: String, _ value: CBORValue, _ encoding: Encoding = .both, diagnostic: String) {
      self.hex = hex
      self.value = value
      self.encoding = encoding
      self.diagnostic = diagnostic
    }
  }

  static let bytes1234 = Data([1, 2, 3, 4])
  static let twentyFive = "[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25]"

  static let integers: [Row] = [
    Row("00", 0, diagnostic: "0"),
    Row("01", 1, diagnostic: "1"),
    Row("0a", 10, diagnostic: "10"),
    Row("17", 23, diagnostic: "23"),
    Row("1818", 24, diagnostic: "24"),
    Row("1819", 25, diagnostic: "25"),
    Row("1864", 100, diagnostic: "100"),
    Row("1903e8", 1000, diagnostic: "1000"),
    Row("1a000f4240", 1_000_000, diagnostic: "1000000"),
    Row("1b000000e8d4a51000", 1_000_000_000_000, diagnostic: "1000000000000"),
    Row("1bffffffffffffffff", .unsigned(UInt64.max), diagnostic: "18446744073709551615"),
    // Appendix A: 18446744073709551616. A bignum prints as the tag it is.
    Row("c249010000000000000000", .tagged(2, .bytes(hex("010000000000000000"))), diagnostic: "2(h'010000000000000000')"),
    Row("3bffffffffffffffff", .negative(UInt64.max), diagnostic: "-18446744073709551616"),
    // Appendix A: -18446744073709551617. A bignum prints as the tag it is.
    Row("c349010000000000000000", .tagged(3, .bytes(hex("010000000000000000"))), diagnostic: "3(h'010000000000000000')"),
    Row("20", -1, diagnostic: "-1"),
    Row("29", -10, diagnostic: "-10"),
    Row("3863", -100, diagnostic: "-100"),
    Row("3903e7", -1000, diagnostic: "-1000"),
  ]

  static let floats: [Row] = [
    Row("f90000", .float(0), .shortest, diagnostic: "0.0"),
    Row("f98000", .float(-0.0), .shortest, diagnostic: "-0.0"),
    Row("f93c00", .float(1), .shortest, diagnostic: "1.0"),
    Row("fb3ff199999999999a", .double(1.1), diagnostic: "1.1"),
    Row("f93e00", .float(1.5), .shortest, diagnostic: "1.5"),
    Row("f97bff", .float(65504), .shortest, diagnostic: "65504.0"),
    Row("fa47c35000", .float(100_000), diagnostic: "100000.0"),
    Row("fa7f7fffff", .float(Float.greatestFiniteMagnitude), diagnostic: "3.4028234663852886e+38"),
    Row("fb7e37e43c8800759c", .double(1.0e300), diagnostic: "1.0e+300"),
    Row("f90001", .float(0x1p-24), .shortest, diagnostic: "5.960464477539063e-8"),
    // Appendix A: 0.00006103515625, the same Double; see appendixASpellsTwoToTheMinus14WithoutAnExponent.
    Row("f90400", .float(0x1p-14), .shortest, diagnostic: "6.103515625e-5"),
    Row("f9c400", .float(-4), .shortest, diagnostic: "-4.0"),
    Row("fbc010666666666666", .double(-4.1), diagnostic: "-4.1"),
    Row("f97c00", .float(.infinity), .shortest, diagnostic: "Infinity"),
    Row("f97e00", .float(.nan), .shortest, diagnostic: "NaN"),
    Row("f9fc00", .float(-.infinity), .shortest, diagnostic: "-Infinity"),
    Row("fa7f800000", .float(.infinity), .wide, diagnostic: "Infinity"),
    Row("fa7fc00000", .float(.nan), .wide, diagnostic: "NaN"),
    Row("faff800000", .float(-.infinity), .wide, diagnostic: "-Infinity"),
    Row("fb7ff0000000000000", .double(.infinity), .wide, diagnostic: "Infinity"),
    Row("fb7ff8000000000000", .double(.nan), .wide, diagnostic: "NaN"),
    Row("fbfff0000000000000", .double(-.infinity), .wide, diagnostic: "-Infinity"),
  ]

  static let simpleValues: [Row] = [
    Row("f4", false, diagnostic: "false"),
    Row("f5", true, diagnostic: "true"),
    Row("f6", .null, diagnostic: "null"),
    Row("f7", .undefined, diagnostic: "undefined"),
    Row("f0", .simple(16), diagnostic: "simple(16)"),
    Row("f8ff", .simple(255), diagnostic: "simple(255)"),
    Row("c074323031332d30332d32315432303a30343a30305a", .tagged(0, "2013-03-21T20:04:00Z"), diagnostic: #"0("2013-03-21T20:04:00Z")"#),
    Row("c11a514b67b0", .tagged(1, 1_363_896_240), diagnostic: "1(1363896240)"),
    Row("c1fb41d452d9ec200000", .tagged(1, .double(1_363_896_240.5)), diagnostic: "1(1363896240.5)"),
    Row("d74401020304", .tagged(23, .bytes(bytes1234)), diagnostic: "23(h'01020304')"),
    Row("d818456449455446", .tagged(24, .bytes(Data("dIETF".utf8))), diagnostic: "24(h'6449455446')"),
    Row("d82076687474703a2f2f7777772e6578616d706c652e636f6d", .tagged(32, "http://www.example.com"), diagnostic: #"32("http://www.example.com")"#),
  ]

  static let strings: [Row] = [
    Row("40", .bytes(Data()), diagnostic: "h''"),
    Row("4401020304", .bytes(bytes1234), diagnostic: "h'01020304'"),
    Row("60", "", diagnostic: #""""#),
    Row("6161", "a", diagnostic: #""a""#),
    Row("6449455446", "IETF", diagnostic: #""IETF""#),
    Row("62225c", "\"\\", diagnostic: #""\"\\""#),
    Row("62c3bc", "\u{00fc}", diagnostic: #""\u00fc""#),
    Row("63e6b0b4", "\u{6c34}", diagnostic: #""\u6c34""#),
    Row("64f0908591", "\u{10151}", diagnostic: #""\ud800\udd51""#),
  ]

  static let containers: [Row] = [
    Row("80", [], diagnostic: "[]"),
    Row("83010203", [1, 2, 3], diagnostic: "[1, 2, 3]"),
    Row("8301820203820405", [1, [2, 3], [4, 5]], diagnostic: "[1, [2, 3], [4, 5]]"),
    Row(
      "98190102030405060708090a0b0c0d0e0f101112131415161718181819",
      .array((1...25).map { CBORValue($0) }),
      diagnostic: twentyFive
    ),
    Row("a0", [:], diagnostic: "{}"),
    Row("a201020304", [1: 2, 3: 4], diagnostic: "{1: 2, 3: 4}"),
    Row("a26161016162820203", ["a": 1, "b": [2, 3]], diagnostic: #"{"a": 1, "b": [2, 3]}"#),
    Row("826161a161626163", ["a", ["b": "c"]], diagnostic: #"["a", {"b": "c"}]"#),
    Row("a56161614161626142616361436164614461656145", ["a": "A", "b": "B", "c": "C", "d": "D", "e": "E"], diagnostic: #"{"a": "A", "b": "B", "c": "C", "d": "D", "e": "E"}"#),
  ]

  static let indefinite: [Row] = [
    // Appendix A: (_ h'0102', h'030405'). Decoding joins the chunks.
    Row("5f42010243030405ff", .bytes(Data([1, 2, 3, 4, 5])), .decodeOnly, diagnostic: "h'0102030405'"),
    // Appendix A: (_ "strea", "ming"). Decoding joins the chunks.
    Row("7f657374726561646d696e67ff", "streaming", .decodeOnly, diagnostic: #""streaming""#),
    // Appendix A: [_ ]. Indefinite lengths are not shown.
    Row("9fff", [], .decodeOnly, diagnostic: "[]"),
    // Appendix A: [_ 1, [2, 3], [_ 4, 5]]. Indefinite lengths are not shown.
    Row("9f018202039f0405ffff", [1, [2, 3], [4, 5]], .decodeOnly, diagnostic: "[1, [2, 3], [4, 5]]"),
    // Appendix A: [_ 1, [2, 3], [4, 5]]. Indefinite lengths are not shown.
    Row("9f01820203820405ff", [1, [2, 3], [4, 5]], .decodeOnly, diagnostic: "[1, [2, 3], [4, 5]]"),
    // Appendix A: [1, [2, 3], [_ 4, 5]]. Indefinite lengths are not shown.
    Row("83018202039f0405ff", [1, [2, 3], [4, 5]], .decodeOnly, diagnostic: "[1, [2, 3], [4, 5]]"),
    // Appendix A: [1, [_ 2, 3], [4, 5]]. Indefinite lengths are not shown.
    Row("83019f0203ff820405", [1, [2, 3], [4, 5]], .decodeOnly, diagnostic: "[1, [2, 3], [4, 5]]"),
    // Appendix A: [_ 1, 2, 3, ..., 25]. Indefinite lengths are not shown.
    Row(
      "9f0102030405060708090a0b0c0d0e0f101112131415161718181819ff",
      .array((1...25).map { CBORValue($0) }),
      .decodeOnly,
      diagnostic: twentyFive
    ),
    // Appendix A: {_ "a": 1, "b": [_ 2, 3]}. Indefinite lengths are not shown.
    Row("bf61610161629f0203ffff", ["a": 1, "b": [2, 3]], .decodeOnly, diagnostic: #"{"a": 1, "b": [2, 3]}"#),
    // Appendix A: ["a", {_ "b": "c"}]. Indefinite lengths are not shown.
    Row("826161bf61626163ff", ["a", ["b": "c"]], .decodeOnly, diagnostic: #"["a", {"b": "c"}]"#),
    // Appendix A: {_ "Fun": true, "Amt": -2}. Indefinite lengths are not shown.
    Row("bf6346756ef563416d7421ff", ["Fun": true, "Amt": -2], .decodeOnly, diagnostic: #"{"Fun": true, "Amt": -2}"#),
  ]

  static let rows: [Row] = integers + floats + simpleValues + strings + containers + indefinite

  @Test(arguments: rows)
  func decodes(row: Row) throws {
    #expect(try CBORValue(decoding: hex(row.hex)) == row.value)
  }

  @Test(arguments: rows.filter { $0.encoding == .both || $0.encoding == .wide })
  func encodes(row: Row) {
    #expect(row.value.encoded == hex(row.hex))
  }

  @Test(arguments: rows.filter { $0.encoding == .both || $0.encoding == .shortest })
  func encodesDeterministically(row: Row) throws {
    #expect(try row.value.deterministicEncoding() == hex(row.hex))
  }

  @Test(arguments: rows.filter { $0.encoding == .both || $0.encoding == .shortest })
  func encodesPreferred(row: Row) throws {
    #expect(row.value.preferredEncoding == hex(row.hex))
    #expect(try CBORValue(decoding: hex(row.hex)).preferredEncoding == hex(row.hex))
  }

  /// A float the row spells wide is written in the width of the row that
  /// spells it shortest.
  @Test(arguments: rows.filter { $0.encoding == .wide })
  func narrowsWideFloats(row: Row) throws {
    let shortest = try #require(Self.rows.first { $0.encoding == .shortest && $0.diagnostic == row.diagnostic })
    #expect(row.value.preferredEncoding == hex(shortest.hex))
    #expect(try row.value.deterministicEncoding() == hex(shortest.hex))
    #expect(try CBORValue(decoding: hex(row.hex)).preferredEncoding == hex(shortest.hex))
  }

  /// A definite-length item without half precision is written back as it came.
  @Test(arguments: rows.filter { $0.encoding == .both || $0.encoding == .wide })
  func reEncodesByteForByte(row: Row) throws {
    #expect(try CBORValue(decoding: hex(row.hex)).encoded == hex(row.hex))
  }

  /// A deterministic item is written back as it came.
  @Test(arguments: rows.filter { $0.encoding == .both || $0.encoding == .shortest })
  func reEncodesDeterministicallyByteForByte(row: Row) throws {
    #expect(try CBORValue(decoding: hex(row.hex)).deterministicEncoding() == hex(row.hex))
  }

  /// The value, the item decoded from the row's bytes and a raw item of those
  /// bytes all print the row's diagnostic notation.
  @Test(arguments: rows)
  func describes(row: Row) throws {
    #expect(row.value.description == row.diagnostic)
    #expect(try CBORValue(decoding: hex(row.hex)).description == row.diagnostic)
    #expect(try CBORRawItem(hex(row.hex)).description == row.diagnostic)
  }

  /// Appendix A writes 2^-14 as 0.00006103515625; the shortest spelling that
  /// reads back takes an exponent, and both read as the same `Double`.
  @Test func appendixASpellsTwoToTheMinus14WithoutAnExponent() {
    #expect(CBORValue.float(0x1p-14).description == "6.103515625e-5")
    #expect(Double("6.103515625e-5") == Double("0.00006103515625"))
    #expect(Double("6.103515625e-5") == 0x1p-14)
  }

  /// Every binary16 decodes to the binary32 of the same value and is written
  /// back in the same two bytes.
  @Test func everyHalfPrecisionPatternRoundTrips() throws {
    for pattern in 0...UInt16.max {
      let item = Data([0xF9, UInt8(pattern >> 8), UInt8(pattern & 0xFF)])
      let value = try CBORValue(decoding: item)
      guard case .float(let float) = value else {
        Issue.record("Half \(pattern) did not decode to a float")
        return
      }
      if pattern & 0x7C00 != 0x7C00 {
        let sign: Float = pattern & 0x8000 == 0 ? 1 : -1
        let exponent = Int(pattern >> 10 & 0x1F)
        let mantissa = Float(pattern & 0x3FF)
        let expected = exponent == 0 ? mantissa * 0x1p-24 : (mantissa + 1024) * Float(sign: .plus, exponent: exponent - 25, significand: 1)
        #expect(float == sign * expected, "Half \(pattern)")
      }
      #expect(try value.deterministicEncoding() == item, "Half \(pattern)")
    }
  }
}
