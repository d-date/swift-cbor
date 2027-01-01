import Foundation
import Testing

@testable import CBOR

/// `preferredEncoding`, RFC 8949 §4.1.
@Suite struct CBORPreferredEncodingTests {
  /// The shortest width that keeps the value, the sign and the NaN payload;
  /// RFC 8949 §4.1's 5.5 and 5555.5 and §4.2.1's 1000000.5 among them.
  static let floats: [(CBORValue, String)] =
    CBORBehaviorTests.shortestFloats + [
      (.float(0), "f90000"),
      (.float(-0.0), "f98000"),
      (.double(5.5), "f94580"),
      (.double(5555.5), "fa45ad9c00"),
      (.double(1_000_000.5), "fa49742408"),
      // Rounds to the half infinity, so it is not a half.
      (.double(65520), "fa477ff000"),
      (.double(0x1p-24 * 1.5), "fa33c00000"),
      (.float(0x1p-14), "f90400"),
      (.double(0x1p-126), "fa00800000"),
      (.double(0x1p-126 - 0x1p-149), "fa007fffff"),
      (.double(0x1p-150), "fb3690000000000000"),
      (.double(.leastNonzeroMagnitude), "fb0000000000000001"),
      (.double(0x1p128), "fb47f0000000000000"),
      (.double(Double(Float.greatestFiniteMagnitude)), "fa7f7fffff"),
      (.double(.infinity), "f97c00"),
      (.float(-.infinity), "f9fc00"),
      (.float(.signalingNaN), "f97d00"),
      (.double(.signalingNaN), "f97d00"),
      (.double(Double(bitPattern: 0xFFF8_0000_0000_0000)), "f9fe00"),
      (.float(Float(bitPattern: 0x7FC0_2000)), "f97e01"),
      (.double(Double(bitPattern: 0x7FF8_0400_0000_0000)), "f97e01"),
      (.float(Float(bitPattern: 0x7FC0_0001)), "fa7fc00001"),
      (.double(Double(bitPattern: 0x7FF8_0000_2000_0000)), "fa7fc00001"),
      (.double(Double(bitPattern: 0x7FF8_0000_0000_0001)), "fb7ff8000000000001"),
      (.double(Double(bitPattern: 0xFFF0_0000_0000_0001)), "fbfff0000000000001"),
    ]

  @Test(arguments: floats)
  func floatsUseTheShortestExactWidth(value: CBORValue, expected: String) throws {
    #expect(value.preferredEncoding == hex(expected))
    #expect(try value.deterministicEncoding() == hex(expected))
  }

  /// Every binary16, held as a `.float` or as a `.double`, is written in its
  /// own two bytes.
  @Test func everyHalfIsWrittenAsAHalf() {
    for pattern in 0...UInt16.max {
      let float = CBORValueDecoder.float(halfBits: pattern)
      let half = Data([0xF9, UInt8(pattern >> 8), UInt8(pattern & 0xFF)])
      #expect(CBORValue.float(float).preferredEncoding == half, "Half \(pattern)")
      #expect(CBORValue.double(Self.widened(float)).preferredEncoding == half, "Half \(pattern)")
    }
  }

  /// `Double(_:)` quiets a signalling NaN, so a NaN is widened by its bits.
  static func widened(_ value: Float) -> Double {
    guard value.isNaN else { return Double(value) }
    let bits = value.bitPattern
    return Double(bitPattern: UInt64(bits >> 31) << 63 | 0x7FF0_0000_0000_0000 | UInt64(bits & 0x7F_FFFF) << 29)
  }

  @Test func mapsKeepTheirOrder() throws {
    let value: CBORValue = [2: .double(1.5), 1: [.double(0.5): .double(2.5)]]
    #expect(value.preferredEncoding == hex("a202f93e0001a1f93800f94100"))
    #expect(try value.deterministicEncoding() == hex("a201a1f93800f9410002f93e00"))
    #expect(value.encoded == hex("a202fb3ff800000000000001a1fb3fe0000000000000fb4004000000000000"))
    // A tag's content is written in the same form.
    #expect(CBORValue.tagged(1, value).preferredEncoding == hex("c1a202f93e0001a1f93800f94100"))
    #expect(try CBORValue.tagged(1, value).deterministicEncoding() == hex("c1a201a1f93800f9410002f93e00"))
    #expect(CBORValue.tagged(1, value).encoded == hex("c1a202fb3ff800000000000001a1fb3fe0000000000000fb4004000000000000"))
  }

  /// The check the documentation gives: decoding and writing back. Map order
  /// and the rules a tag adds are not part of it.
  @Test(arguments: [
    ("f97e01", true), ("fa7fc00001", true), ("fb7ff8000000000001", true), ("a202010101", true), ("c2420005", true),
    ("1801", false), ("fa3f800000", false), ("fb3ff0000000000000", false), ("fa7fc02000", false), ("9f01ff", false),
    ("5f4101ff", false), ("d9000101", false),
  ])
  func writingBackTellsPreferredSerialization(item: String, isPreferred: Bool) throws {
    #expect(try (CBORValue(decoding: hex(item)).preferredEncoding == hex(item)) == isPreferred)
  }

  /// §4.1 leaves the preference unenforced, so `.raw` is written as it is,
  /// as ``CBORValue/encoded`` writes it.
  @Test func rawItemsAreWrittenAsTheyAre() throws {
    for item in ["a203040102", "1801", "9fff", "fa3f800000", "fb7ff8000000000000"] {
      let raw = try CBORRawItem(hex(item))
      #expect(CBORValue.array([.raw(raw)]).preferredEncoding == hex("81" + item), "\(item)")
    }
    let deep = try CBORRawItem(Data(repeating: 0x81, count: 64) + hex("80"), options: CBORDecodingOptions(maxDepth: 65))
    #expect(CBORValue.raw(deep).preferredEncoding == deep.bytes)
    // The deterministic form still checks `.raw`, in a map's values and a tag's content too.
    #expect(throws: CBORError.notDeterministic) {
      try CBORValue.map([1: .raw(CBORRawItem(hex("1801")))]).deterministicEncoding()
    }
    #expect(throws: CBORError.notDeterministic) {
      try CBORValue.tagged(1, .raw(CBORRawItem(hex("1801")))).deterministicEncoding()
    }
  }

  /// Past a page the output is not zeroed before it is written.
  @Test func aLongItemIsWrittenInFull() throws {
    let value = CBORValue.array((0..<2000).map { .double(Double($0) / 4) })
    let preferred = value.preferredEncoding
    #expect(preferred.count == 6003)
    #expect(try preferred == value.deterministicEncoding())
    #expect(try CBORValue(decoding: preferred) == value)
    #expect(value.encoded.count == 18003)
  }

  /// Preferred serialization is `encoded` with the shortest floats and
  /// `deterministicEncoding()` without the sorting.
  @Test func generatedItemsMatchTheOtherEncodings() throws {
    var generator = CBORBehaviorTests.SplitMix64(seed: 0x0CB0_8949_0401)
    for _ in 0..<2000 {
      let value = CBORBehaviorTests.randomValue(&generator, depth: 0)
      let preferred = value.preferredEncoding
      let deterministic = try value.deterministicEncoding()
      let decoded = try CBORValue(decoding: preferred)
      #expect(decoded == value)
      // The diagnostic notation shows map order and the sign of zero, not widths.
      #expect(decoded.description == value.description)
      #expect(decoded.preferredEncoding == preferred)
      #expect(try decoded.deterministicEncoding() == deterministic)
      #expect(preferred.count == deterministic.count)
      if !value.contains(where: { ($0.mapValue?.count ?? 0) > 1 }) {
        #expect(preferred == deterministic)
      }
      if !value.contains(where: { $0.doubleValue != nil }) {
        #expect(preferred == value.encoded)
      }
    }
  }
}

extension CBORValue {
  /// Whether this item, or one inside it, satisfies `predicate`.
  fileprivate func contains(where predicate: (CBORValue) -> Bool) -> Bool {
    if predicate(self) { return true }
    switch self {
    case .array(let elements): return elements.contains { $0.contains(where: predicate) }
    case .map(let map): return map.contains { $0.key.contains(where: predicate) || $0.value.contains(where: predicate) }
    case .tagged(_, let value): return value.contains(where: predicate)
    default: return false
    }
  }
}
