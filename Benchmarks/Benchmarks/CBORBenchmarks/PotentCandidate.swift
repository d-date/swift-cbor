import PotentCBOR

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

struct PotentCandidate: Candidate {
  static let name = "PotentCBOR"

  enum Failure: Error { case unexpected }

  let workload: Workload
  let inputs: [Data]
  let trees: [CBOR]

  init(_ workload: Workload, _ buffers: [[UInt8]]) throws {
    self.workload = workload
    inputs = buffers.map { Data($0) }
    trees = try inputs.map { try CBORSerialization.cbor(from: $0) }
  }

  func decode() throws -> Int {
    switch workload {
    case .mdoc:
      return try Self.readMdoc(inputs[0])
    case .coseMaps:
      var total = 0
      for input in inputs {
        guard case .map(let map) = try CBORSerialization.cbor(from: input) else {
          throw Failure.unexpected
        }
        total &+= map.count
      }
      return total
    default:
      switch try CBORSerialization.cbor(from: inputs[0]) {
      case .array(let elements): return elements.count
      case .byteString(let data): return data.count
      default: return 0
      }
    }
  }

  static func readMdoc(_ bytes: Data) throws -> Int {
    let root = try CBORSerialization.cbor(from: bytes)
    var sum = 0
    guard case .array(let documents)? = root["documents"],
      case .map(let issuerSigned)? = documents[0]["issuerSigned"],
      case .map(let namespaces)? = issuerSigned["nameSpaces"],
      case .array(let auth)? = issuerSigned["issuerAuth"]
    else { throw Failure.unexpected }
    for (_, items) in namespaces {
      guard case .array(let items) = items else { throw Failure.unexpected }
      for item in items {
        guard case .tagged(_, .byteString(let bytes)) = item else { throw Failure.unexpected }
        let decoded = try CBORSerialization.cbor(from: bytes)
        guard case .unsignedInt(let id)? = decoded["digestID"],
          case .utf8String(let identifier)? = decoded["elementIdentifier"],
          case .byteString(let random)? = decoded["random"], decoded["elementValue"] != nil
        else { throw Failure.unexpected }
        sum &+= Int(id) &+ identifier.utf8.count &+ random.count
      }
    }
    guard case .byteString(let payloadBytes) = auth[2],
      case .tagged(_, .byteString(let msoBytes)) = try CBORSerialization.cbor(from: payloadBytes)
    else { throw Failure.unexpected }
    let mso = try CBORSerialization.cbor(from: msoBytes)
    guard case .map(let digests)? = mso["valueDigests"],
      case .map(let inner)? = digests.values.first
    else { throw Failure.unexpected }
    return sum &+ inner.count
  }

  func encode() throws -> Int {
    try trees.reduce(0) { try $0 &+ CBORSerialization.data(from: $1).count }
  }

  func encodeDeterministic() throws -> Int? {
    try trees.reduce(0) {
      try $0 &+ CBORSerialization.data(from: $1, options: [.deterministic]).count
    }
  }

  func lookup() -> Int? {
    switch workload {
    case .records:
      guard case .array(let records) = trees[0] else { return nil }
      return records.reduce(0) {
        guard case .double(let value)? = $1["score"] else { return $0 }
        return $0 &+ Int(truncatingIfNeeded: value.bitPattern)
      }
    case .coseMaps:
      return trees.reduce(0) {
        switch $1[1] {
        case .unsignedInt(let value)?: return $0 &+ Int(value)
        case .negativeInt(let value)?: return $0 &- 1 &- Int(value)
        default: return $0 &+ 1
        }
      }
    default:
      return nil
    }
  }

  func itemCount() -> Int {
    trees.reduce(0) { $0 + Self.count($1) }
  }

  static func count(_ value: CBOR) -> Int {
    switch value {
    case .array(let elements): 1 + elements.reduce(0) { $0 + count($1) }
    case .map(let map): 1 + map.reduce(0) { $0 + count($1.key) + count($1.value) }
    case .tagged(_, let inner): 1 + count(inner)
    default: 1
    }
  }
}
