import Foundation
import Testing

@testable import CBOR

/// RFC 8949 Appendix A, Table 6, row by row.
@Suite struct RFC8949AppendixATests {
  /// Which encoders produce the row's bytes from its value.
  enum Encoding {
    /// `encoded` and `deterministicEncoding()` both.
    case both
    /// `encoded` only: the row spells a float wider than it needs.
    case wide
    /// `deterministicEncoding()` only: the row holds a half-precision float.
    case shortest
    /// Neither: the row is indefinite-length.
    case decodeOnly
  }

  struct Row: CustomTestStringConvertible {
    let hex: String
    let value: CBORValue
    let encoding: Encoding
    var testDescription: String { hex }

    init(_ hex: String, _ value: CBORValue, _ encoding: Encoding = .both) {
      self.hex = hex
      self.value = value
      self.encoding = encoding
    }
  }

  static let bytes1234 = Data([1, 2, 3, 4])

  static let integers: [Row] = [
    Row("00", 0),
    Row("01", 1),
    Row("0a", 10),
    Row("17", 23),
    Row("1818", 24),
    Row("1819", 25),
    Row("1864", 100),
    Row("1903e8", 1000),
    Row("1a000f4240", 1_000_000),
    Row("1b000000e8d4a51000", 1_000_000_000_000),
    Row("1bffffffffffffffff", .unsigned(UInt64.max)),
    Row("c249010000000000000000", .tagged(2, .bytes(hex("010000000000000000")))),
    Row("3bffffffffffffffff", .negative(UInt64.max)),
    Row("c349010000000000000000", .tagged(3, .bytes(hex("010000000000000000")))),
    Row("20", -1),
    Row("29", -10),
    Row("3863", -100),
    Row("3903e7", -1000),
  ]

  static let floats: [Row] = [
    Row("f90000", .float(0), .shortest),
    Row("f98000", .float(-0.0), .shortest),
    Row("f93c00", .float(1), .shortest),
    Row("fb3ff199999999999a", .double(1.1)),
    Row("f93e00", .float(1.5), .shortest),
    Row("f97bff", .float(65504), .shortest),
    Row("fa47c35000", .float(100_000)),
    Row("fa7f7fffff", .float(Float.greatestFiniteMagnitude)),
    Row("fb7e37e43c8800759c", .double(1.0e300)),
    Row("f90001", .float(0x1p-24), .shortest),
    Row("f90400", .float(0x1p-14), .shortest),
    Row("f9c400", .float(-4), .shortest),
    Row("fbc010666666666666", .double(-4.1)),
    Row("f97c00", .float(.infinity), .shortest),
    Row("f97e00", .float(.nan), .shortest),
    Row("f9fc00", .float(-.infinity), .shortest),
    Row("fa7f800000", .float(.infinity), .wide),
    Row("fa7fc00000", .float(.nan), .wide),
    Row("faff800000", .float(-.infinity), .wide),
    Row("fb7ff0000000000000", .double(.infinity), .wide),
    Row("fb7ff8000000000000", .double(.nan), .wide),
    Row("fbfff0000000000000", .double(-.infinity), .wide),
  ]

  static let simpleValues: [Row] = [
    Row("f4", false),
    Row("f5", true),
    Row("f6", .null),
    Row("f7", .undefined),
    Row("f0", .simple(16)),
    Row("f8ff", .simple(255)),
    Row("c074323031332d30332d32315432303a30343a30305a", .tagged(0, "2013-03-21T20:04:00Z")),
    Row("c11a514b67b0", .tagged(1, 1_363_896_240)),
    Row("c1fb41d452d9ec200000", .tagged(1, .double(1_363_896_240.5))),
    Row("d74401020304", .tagged(23, .bytes(bytes1234))),
    Row("d818456449455446", .tagged(24, .bytes(Data("dIETF".utf8)))),
    Row("d82076687474703a2f2f7777772e6578616d706c652e636f6d", .tagged(32, "http://www.example.com")),
  ]

  static let strings: [Row] = [
    Row("40", .bytes(Data())),
    Row("4401020304", .bytes(bytes1234)),
    Row("60", ""),
    Row("6161", "a"),
    Row("6449455446", "IETF"),
    Row("62225c", "\"\\"),
    Row("62c3bc", "\u{00fc}"),
    Row("63e6b0b4", "\u{6c34}"),
    Row("64f0908591", "\u{10151}"),
  ]

  static let containers: [Row] = [
    Row("80", []),
    Row("83010203", [1, 2, 3]),
    Row("8301820203820405", [1, [2, 3], [4, 5]]),
    Row(
      "98190102030405060708090a0b0c0d0e0f101112131415161718181819",
      .array((1...25).map { CBORValue($0) })
    ),
    Row("a0", [:]),
    Row("a201020304", [1: 2, 3: 4]),
    Row("a26161016162820203", ["a": 1, "b": [2, 3]]),
    Row("826161a161626163", ["a", ["b": "c"]]),
    Row("a56161614161626142616361436164614461656145", ["a": "A", "b": "B", "c": "C", "d": "D", "e": "E"]),
  ]

  static let indefinite: [Row] = [
    Row("5f42010243030405ff", .bytes(Data([1, 2, 3, 4, 5])), .decodeOnly),
    Row("7f657374726561646d696e67ff", "streaming", .decodeOnly),
    Row("9fff", [], .decodeOnly),
    Row("9f018202039f0405ffff", [1, [2, 3], [4, 5]], .decodeOnly),
    Row("9f01820203820405ff", [1, [2, 3], [4, 5]], .decodeOnly),
    Row("83018202039f0405ff", [1, [2, 3], [4, 5]], .decodeOnly),
    Row("83019f0203ff820405", [1, [2, 3], [4, 5]], .decodeOnly),
    Row(
      "9f0102030405060708090a0b0c0d0e0f101112131415161718181819ff",
      .array((1...25).map { CBORValue($0) }),
      .decodeOnly
    ),
    Row("bf61610161629f0203ffff", ["a": 1, "b": [2, 3]], .decodeOnly),
    Row("826161bf61626163ff", ["a", ["b": "c"]], .decodeOnly),
    Row("bf6346756ef563416d7421ff", ["Fun": true, "Amt": -2], .decodeOnly),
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
