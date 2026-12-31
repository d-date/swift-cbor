import CBOR

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

enum Workload: Int, CaseIterable, Sendable {
  case mdoc, records, integers, doubles, bigBytes, smallBytes, coseMaps

  var name: String {
    switch self {
    case .mdoc: "1-mdoc"
    case .records: "2-records"
    case .integers: "3a-integers"
    case .doubles: "3b-doubles"
    case .bigBytes: "4a-bytes-1MiB"
    case .smallBytes: "4b-bytes-1000x1KiB"
    case .coseMaps: "5-cose-maps"
    }
  }
}

struct SplitMix64 {
  var state: UInt64

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }

  mutating func below(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }

  mutating func bytes(_ count: Int) -> [UInt8] {
    (0..<count).map { _ in UInt8(truncatingIfNeeded: next() >> 24) }
  }

  mutating func text(_ count: Int) -> String {
    let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ".utf8)
    return String(decoding: (0..<count).map { _ in alphabet[below(alphabet.count)] }, as: UTF8.self)
  }
}

private func map(_ pairs: (CBORValue, CBORValue)...) -> CBORValue {
  .map(try! CBORMap(pairs))
}

/// The encoded bytes of a workload, generated from a fixed seed.
enum Fixtures {
  static func buffers(for workload: Workload) -> [[UInt8]] {
    var rng = SplitMix64(state: 0xC0DE_CAFE &+ UInt64(workload.rawValue))
    switch workload {
    case .mdoc: return [encode(mdoc(&rng))]
    case .records: return [encode(records(&rng))]
    case .integers: return [encode(integers(&rng))]
    case .doubles: return [encode(doubles(&rng))]
    case .bigBytes: return [encode(.bytes(Data(rng.bytes(1 << 20))))]
    case .smallBytes:
      return [encode(.array((0..<1000).map { _ in .bytes(Data(rng.bytes(1024))) }))]
    case .coseMaps: return (0..<1000).map { _ in encode(coseMap(&rng)) }
    }
  }

  static func encode(_ value: CBORValue) -> [UInt8] { Array(value.encoded) }

  /// FNV-1a, so that a change in the generated data shows.
  static func digest(_ buffers: [[UInt8]]) -> UInt64 {
    var hash: UInt64 = 0xCBF2_9CE4_8422_2325
    for buffer in buffers {
      for byte in buffer { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3 }
    }
    return hash
  }

  static func mdoc(_ rng: inout SplitMix64) -> CBORValue {
    let namespace = "org.iso.18013.5.1"
    let fullDate: (inout SplitMix64) -> CBORValue = { rng in
      .tagged(1004, .text("19\(70 + rng.below(30))-0\(1 + rng.below(9))-1\(rng.below(9))"))
    }
    let values: [(String, CBORValue)] = [
      ("family_name", .text(rng.text(9))),
      ("given_name", .text(rng.text(7))),
      ("birth_date", fullDate(&rng)),
      ("issue_date", fullDate(&rng)),
      ("expiry_date", fullDate(&rng)),
      ("issuing_country", "JP"),
      ("issuing_authority", .text(rng.text(24))),
      ("document_number", .text(rng.text(12))),
      ("portrait", .bytes(Data(rng.bytes(10 * 1024)))),
      (
        "driving_privileges",
        .array([
          map(
            ("vehicle_category_code", .text("B")),
            ("issue_date", fullDate(&rng)),
            ("expiry_date", fullDate(&rng))
          ),
          map(
            ("vehicle_category_code", .text("A")),
            ("issue_date", fullDate(&rng)),
            ("expiry_date", fullDate(&rng))
          ),
        ])
      ),
      ("un_distinguishing_sign", "J"),
      ("administrative_number", .text(rng.text(16))),
      ("sex", 1),
      ("height", 172),
      ("weight", 64),
      ("eye_colour", "brown"),
      ("hair_colour", "black"),
      ("birth_place", .text(rng.text(10))),
      ("age_over_18", true),
      ("nationality", "JP"),
    ]
    var items: [CBORValue] = []
    var digests: [(CBORValue, CBORValue)] = []
    for (index, (identifier, value)) in values.enumerated() {
      let item = map(
        ("digestID", CBORValue(index)),
        ("random", .bytes(Data(rng.bytes(16 + rng.below(17))))),
        ("elementIdentifier", .text(identifier)),
        ("elementValue", value)
      )
      let wrapped = Data(encode(item))
      items.append(.tagged(24, .bytes(wrapped)))
      digests.append((CBORValue(index), .bytes(Data(rng.bytes(32)))))
    }
    let mso = map(
      ("version", "1.0"),
      ("digestAlgorithm", "SHA-256"),
      ("valueDigests", map((.text(namespace), .map(try! CBORMap(digests))))),
      (
        "deviceKeyInfo",
        map(
          (
            "deviceKey",
            map(
              (1, 2),
              (-1, 1),
              (-2, .bytes(Data(rng.bytes(32)))),
              (-3, .bytes(Data(rng.bytes(32))))
            )
          )
        )
      ),
      ("docType", "org.iso.18013.5.1.mDL"),
      (
        "validityInfo",
        map(
          ("signed", .tagged(0, "2026-01-01T00:00:00Z")),
          ("validFrom", .tagged(0, "2026-01-01T00:00:00Z")),
          ("validUntil", .tagged(0, "2031-01-01T00:00:00Z"))
        )
      )
    )
    let payload = CBORValue.tagged(24, .bytes(Data(encode(mso))))
    let issuerAuth = CBORValue.array([
      .bytes(Data(encode(map((1, -7))))),
      map(
        (
          33,
          .array([.bytes(Data(rng.bytes(800))), .bytes(Data(rng.bytes(790)))])
        )
      ),
      .bytes(Data(encode(payload))),
      .bytes(Data(rng.bytes(64))),
    ])
    return map(
      ("version", "1.0"),
      (
        "documents",
        .array([
          map(
            ("docType", "org.iso.18013.5.1.mDL"),
            (
              "issuerSigned",
              map(
                ("nameSpaces", map((.text(namespace), .array(items)))),
                ("issuerAuth", issuerAuth)
              )
            )
          )
        ])
      ),
      ("status", 0)
    )
  }

  static func records(_ rng: inout SplitMix64) -> CBORValue {
    .array(
      (0..<1000).map { index in
        map(
          ("id", CBORValue(index * 7919)),
          ("name", .text(rng.text(5 + rng.below(11)))),
          ("score", .double(Double(rng.next() >> 11) / Double(1 << 53) * 1000)),
          ("tags", .array((0..<rng.below(5)).map { _ in .text(rng.text(3 + rng.below(6))) })),
          ("active", .bool(rng.below(2) == 0))
        )
      }
    )
  }

  static func integers(_ rng: inout SplitMix64) -> CBORValue {
    let widths: [UInt64] = [23, 255, 65535, 4_294_967_295, .max]
    return .array(
      (0..<10_000).map { _ in
        let width = widths[rng.below(widths.count)]
        let magnitude = width == .max ? rng.next() : rng.next() % (width + 1)
        return rng.below(4) == 0 ? .negative(magnitude) : .unsigned(magnitude)
      }
    )
  }

  static func doubles(_ rng: inout SplitMix64) -> CBORValue {
    .array((0..<10_000).map { _ in .double(Double(rng.next() >> 11) / Double(1 << 53) * 1e6) })
  }

  static func coseMap(_ rng: inout SplitMix64) -> CBORValue {
    var pairs: [(CBORValue, CBORValue)] = [(1, CBORValue(-7 + rng.below(3)))]
    let optional: [(CBORValue, CBORValue)] = [
      (4, .bytes(Data(rng.bytes(8 + rng.below(9))))),
      (5, .bytes(Data(rng.bytes(12)))),
      (3, .text("application/cbor")),
      (-1, 1),
      (33, .bytes(Data(rng.bytes(32)))),
    ]
    pairs += optional.prefix(2 + rng.below(optional.count - 1))
    return .map(try! CBORMap(pairs))
  }
}
