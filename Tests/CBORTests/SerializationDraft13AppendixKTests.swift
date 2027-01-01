import CBOR
import Foundation
import Testing

/// draft-ietf-cbor-serialization-13, Appendix K.2: the 25 example data items, tested as K.1.1 (encode) and K.1.2 (decode) describe.
///
/// <https://datatracker.ietf.org/doc/draft-ietf-cbor-serialization/13/>. The draft is not an RFC, and its examples may still change. The version is in the name so that a later revision gets a file of its own, and `knownDifferences` lists what to review when it becomes one.
@Suite struct SerializationDraft13AppendixKTests {
  struct Example: CustomTestStringConvertible, Sendable {
    /// The draft's file name without `.edn`.
    let name: String
    /// The edn-representations, written by hand as values: one per map order, none for `float_nan_payload`, for which the draft has none. A float is a `.double`, as K.1 suggests passing it.
    let values: [CBORValue]
    let general: [String]
    let preferredPlus: [String]
    let deterministic: [String]
    var testDescription: String { name }

    init(_ name: String, _ values: [CBORValue], general: [String], preferredPlus: [String], deterministic: [String]) {
      self.name = name
      self.values = values
      self.general = general
      self.preferredPlus = preferredPlus
      self.deterministic = deterministic
    }
  }

  /// One of an example's general serializations.
  struct Input: CustomTestStringConvertible, Sendable {
    let example: Example
    let hex: String
    var testDescription: String { "\(example.name) \(hex)" }
  }

  /// `float_nan_payload`: the signalling NaN whose half-precision significand is 0x1ff, which no EDN spells.
  static let nanPayload = CBORValue.double(Double(bitPattern: 0x7FF7_FC00_0000_0000))

  static let examples: [Example] = [
    Example(
      "zero",
      [0],
      general: ["00", "1800", "190000", "1a00000000", "1b0000000000000000", "c2420000", "c240"],
      preferredPlus: ["00"],
      deterministic: ["00"]
    ),
    Example(
      "three",
      [3],
      general: ["03", "1803", "190003", "1a00000003", "1b0000000000000003", "c2420003"],
      preferredPlus: ["03"],
      deterministic: ["03"]
    ),
    Example(
      "minus_twenty_five",
      [-25],
      general: ["3818", "390018", "3a00000018", "3b0000000000000018", "c3420018"],
      preferredPlus: ["3818"],
      deterministic: ["3818"]
    ),
    // -18446744073709551616, -1 - (2^64 - 1).
    Example(
      "65_bit_neg",
      [.negative(UInt64.max)],
      general: ["3bffffffffffffffff", "c348ffffffffffffffff"],
      preferredPlus: ["3bffffffffffffffff"],
      deterministic: ["3bffffffffffffffff"]
    ),
    Example(
      "byte_string",
      [.bytes(Data([0x01, 0x02, 0x03]))],
      general: ["43010203", "5f4101420203ff", "5f5801015a000000020203ff"],
      preferredPlus: ["43010203"],
      deterministic: ["43010203"]
    ),
    Example(
      "text_string",
      ["hi there"],
      general: ["686869207468657265", "7f686869207468657265ff", "7f64686920746468657265ff", "7f790004686920747b000000000000000468657265ff"],
      preferredPlus: ["686869207468657265"],
      deterministic: ["686869207468657265"]
    ),
    Example(
      "array",
      [[1, 2, 3]],
      general: ["83010203", "9f010203ff"],
      preferredPlus: ["83010203"],
      deterministic: ["83010203"]
    ),
    Example(
      "map",
      [
        [1: "x", 2: "y", 3: "z"],
        [1: "x", 3: "z", 2: "y"],
        [2: "y", 3: "z", 1: "x"],
        [2: "y", 1: "x", 3: "z"],
        [3: "z", 1: "x", 2: "y"],
        [3: "z", 2: "y", 1: "x"],
      ],
      general: [
        "a301617802617903617a", "a301617803617a026179", "a302617903617a016178", "a302617901617803617a", "a303617a016178026179", "a303617a026179016178",
        "bf03617a026179016178ff", "a31a00000003617a19000261791b00000000000000016178",
      ],
      preferredPlus: ["a301617802617903617a", "a301617803617a026179", "a302617903617a016178", "a302617901617803617a", "a303617a016178026179", "a303617a026179016178"],
      deterministic: ["a301617802617903617a"]
    ),
    Example(
      "map_strings",
      [
        ["abc": 1, "def": 2, "ghi": 3],
        ["abc": 1, "ghi": 3, "def": 2],
        ["def": 2, "abc": 1, "ghi": 3],
        ["def": 2, "ghi": 3, "abc": 1],
        ["ghi": 3, "abc": 1, "def": 2],
        ["ghi": 3, "def": 2, "abc": 1],
      ],
      general: [
        "a3636162630163646566026367686903", "a3636162630163676869036364656602", "a3636465660263616263016367686903", "a3636465660263676869036361626301", "a3636768690363616263016364656602", "a3636768690363646566026361626301",
        "bf636162630163646566026367686903ff", "bf7f6161626263ff017f6264656166ff027f63676869ff03ff",
      ],
      preferredPlus: ["a3636162630163646566026367686903", "a3636162630163676869036364656602", "a3636465660263616263016367686903", "a3636465660263676869036361626301", "a3636768690363616263016364656602", "a3636768690363646566026361626301"],
      deterministic: ["a3636162630163646566026367686903"]
    ),
    // 79228162514264337593543950335, 2^96 - 1: beyond major type 0, so a bignum.
    Example(
      "positive_bignum",
      [.tagged(2, .bytes(Data(repeating: 0xFF, count: 12)))],
      general: ["c24cffffffffffffffffffffffff", "c24e0000ffffffffffffffffffffffff"],
      preferredPlus: ["c24cffffffffffffffffffffffff"],
      deterministic: ["c24cffffffffffffffffffffffff"]
    ),
    // -18446744073709551617, -1 - 2^64: beyond major type 1, so a bignum.
    Example(
      "negative_bignum",
      [.tagged(3, .bytes(Data([0x01, 0, 0, 0, 0, 0, 0, 0, 0])))],
      general: ["c349010000000000000000", "c34c000000010000000000000000", "c35f450000000001480000000000000000ff"],
      preferredPlus: ["c349010000000000000000"],
      deterministic: ["c349010000000000000000"]
    ),
    Example(
      "date_epoch_tag",
      [.tagged(1, 1_776_614_355)],
      general: ["c11a69e4fbd3", "d8011a69e4fbd3", "d900011a69e4fbd3", "da000000011a69e4fbd3", "db00000000000000011a69e4fbd3", "c11b0000000069e4fbd3"],
      preferredPlus: ["c11a69e4fbd3"],
      deterministic: ["c11a69e4fbd3"]
    ),
    Example(
      "date_string_tag",
      [.tagged(0, "2026-04-19T03:59:15Z")],
      general: [
        "c074323032362d30342d31395430333a35393a31355a", "d80074323032362d30342d31395430333a35393a31355a", "d9000074323032362d30342d31395430333a35393a31355a",
        "da0000000074323032362d30342d31395430333a35393a31355a", "db000000000000000074323032362d30342d31395430333a35393a31355a",
        "c07f74323032362d30342d31395430333a35393a31355aff", "c07f6232307232362d30342d31395430333a35393a31355aff",
      ],
      preferredPlus: ["c074323032362d30342d31395430333a35393a31355a"],
      deterministic: ["c074323032362d30342d31395430333a35393a31355a"]
    ),
    Example(
      "true",
      [true],
      general: ["f5"],
      preferredPlus: ["f5"],
      deterministic: ["f5"]
    ),
    Example(
      "simple111",
      [.simple(111)],
      general: ["f86f"],
      preferredPlus: ["f86f"],
      deterministic: ["f86f"]
    ),
    Example(
      "float_zero",
      [.double(0.0)],
      general: ["f90000", "fa00000000", "fb0000000000000000"],
      preferredPlus: ["f90000"],
      deterministic: ["f90000"]
    ),
    Example(
      "float_double",
      [.double(1.7976931348623157e+308)],
      general: ["fb7fefffffffffffff"],
      preferredPlus: ["fb7fefffffffffffff"],
      deterministic: ["fb7fefffffffffffff"]
    ),
    Example(
      "float_double_subnormal",
      [.double(-5.0e-324)],
      general: ["fb8000000000000001"],
      preferredPlus: ["fb8000000000000001"],
      deterministic: ["fb8000000000000001"]
    ),
    Example(
      "float_single",
      [.double(-16777216.0)],
      general: ["fbc170000000000000", "facb800000"],
      preferredPlus: ["facb800000"],
      deterministic: ["facb800000"]
    ),
    Example(
      "float_single_subnormal",
      [.double(5.8774717541114375E-39)],
      general: ["fb3800000000000000", "fa00400000"],
      preferredPlus: ["fa00400000"],
      deterministic: ["fa00400000"]
    ),
    Example(
      "float_half",
      [.double(65504.0)],
      general: ["fb40effc0000000000", "fa477fe000", "f97bff"],
      preferredPlus: ["f97bff"],
      deterministic: ["f97bff"]
    ),
    Example(
      "float_half_subnormal",
      [.double(3.0517578125E-5)],
      general: ["fb3f00000000000000", "fa38000000", "f90200"],
      preferredPlus: ["f90200"],
      deterministic: ["f90200"]
    ),
    Example(
      "float_neg_infinity",
      [.double(-.infinity)],
      general: ["f9fc00", "faff800000", "fbfff0000000000000"],
      preferredPlus: ["f9fc00"],
      deterministic: ["f9fc00"]
    ),
    Example(
      "float_quiet_nan",
      [.double(.nan)],
      general: ["f97e00", "fa7fc00000", "fb7ff8000000000000"],
      preferredPlus: ["f97e00"],
      deterministic: ["f97e00"]
    ),
    Example(
      "float_nan_payload",
      [],
      general: ["f97dff", "fa7fbfe000", "fb7ff7fc0000000000"],
      preferredPlus: [],
      deterministic: []
    ),
  ]

  /// Where swift-cbor and the draft part, by general serialization: the value the input decodes to and what `deterministicEncoding()` and `preferredEncoding` write for it, which is neither the example's deterministic serialization nor one of its preferred-plus serializations. Each entry is a point to review when the draft becomes an RFC.
  static let knownDifferences: [String: (decoded: CBORValue, written: String)] = [
    // A bignum in the range of major types 0 and 1. The draft makes it the
    // integer (§4.1 item 5, §4.2 item 5); swift-cbor keeps tags 2 and 3 as
    // tags, unequal to integers in the basic generic data model (RFC 8949
    // §3.4.3), and writes their content as it is.
    "c2420000": (.tagged(2, .bytes(Data([0x00, 0x00]))), "c2420000"),  // zero
    "c240": (.tagged(2, .bytes(Data())), "c240"),  // zero
    "c2420003": (.tagged(2, .bytes(Data([0x00, 0x03]))), "c2420003"),  // three
    "c3420018": (.tagged(3, .bytes(Data([0x00, 0x18]))), "c3420018"),  // minus_twenty_five
    "c348ffffffffffffffff": (.tagged(3, .bytes(Data(repeating: 0xFF, count: 8))), "c348ffffffffffffffff"),  // 65_bit_neg
    // A bignum beyond that range, with leading zeros. The draft leaves them
    // out (§4.1 item 5); swift-cbor writes the content as it is, in one
    // definite-length byte string.
    "c24e0000ffffffffffffffffffffffff": (.tagged(2, .bytes(hex("0000ffffffffffffffffffffffff"))), "c24e0000ffffffffffffffffffffffff"),  // positive_bignum
    "c34c000000010000000000000000": (.tagged(3, .bytes(hex("000000010000000000000000"))), "c34c000000010000000000000000"),  // negative_bignum
    "c35f450000000001480000000000000000ff": (.tagged(3, .bytes(hex("00000000010000000000000000"))), "c34d00000000010000000000000000"),  // negative_bignum
    // A NaN with a payload. It decodes with the payload, as K.2 asks of
    // general serialization. The draft has no preferred-plus or deterministic serialization of
    // it (§4.1 item 4: reject it or write f97e00); swift-cbor writes the
    // shortest width that keeps its sign and payload (RFC 8949 §4.1, §4.2.1).
    "f97dff": (nanPayload, "f97dff"),
    "fa7fbfe000": (nanPayload, "f97dff"),
    "fb7ff7fc0000000000": (nanPayload, "f97dff"),
  ]

  static let inputs: [Input] = examples.flatMap { example in example.general.map { Input(example: example, hex: $0) } }

  /// K.1.2 for general serialization: every input decodes, to the example's value or to its known difference, and reads back the same from `encoded`.
  @Test(arguments: inputs)
  func decodes(input: Input) throws {
    let decoded = try CBORValue(decoding: hex(input.hex))
    #expect(decoded == Self.knownDifferences[input.hex]?.decoded ?? input.example.values.first)
    #expect(try CBORValue(decoding: decoded.encoded) == decoded)
  }

  /// The decoded input, written again, is the example's deterministic serialization from `deterministicEncoding()` and one of its preferred-plus serializations from `preferredEncoding`, unless it is a known difference.
  @Test(arguments: inputs)
  func reencodes(input: Input) throws {
    let decoded = try CBORValue(decoding: hex(input.hex))
    Self.expect(try decoded.deterministicEncoding(), in: input.example.deterministic, for: input)
    Self.expect(decoded.preferredEncoding, in: input.example.preferredPlus, for: input)
  }

  /// K.1.1: `encoded` writes each value as one of the general serializations, `preferredEncoding` as one of the preferred-plus serializations, and `deterministicEncoding()` as the deterministic one.
  @Test(arguments: examples)
  func encodes(example: Example) throws {
    for value in example.values {
      #expect(example.general.map(hex).contains(value.encoded))
      #expect(example.preferredPlus.map(hex).contains(value.preferredEncoding))
      #expect(try example.deterministic.map(hex).contains(value.deterministicEncoding()))
    }
  }

  /// `written` is in `column`, or is the input's known difference and is not.
  static func expect(_ written: Data, in column: [String], for input: Input, sourceLocation: SourceLocation = #_sourceLocation) {
    if let known = knownDifferences[input.hex] {
      #expect(written == hex(known.written), sourceLocation: sourceLocation)
      #expect(!column.map(hex).contains(written), sourceLocation: sourceLocation)
    } else {
      #expect(column.map(hex).contains(written), sourceLocation: sourceLocation)
    }
  }
}
