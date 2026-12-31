import CBOR

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

struct OursCandidate: Candidate {
  static let name = "swift-cbor"

  let workload: Workload
  let inputs: [Data]
  let trees: [CBORValue]

  init(_ workload: Workload, _ buffers: [[UInt8]]) throws {
    self.workload = workload
    inputs = buffers.map { Data($0) }
    trees = try inputs.map { try CBORValue(decoding: $0) }
  }

  func decode() throws -> Int {
    switch workload {
    case .mdoc:
      return try Self.readMdoc(inputs[0])
    case .coseMaps:
      var total = 0
      for input in inputs { total &+= try CBORValue(decoding: input).mapValue!.count }
      return total
    default:
      switch try CBORValue(decoding: inputs[0]) {
      case .array(let elements): return elements.count
      case .bytes(let data): return data.count
      default: return 0
      }
    }
  }

  static func readMdoc(_ bytes: Data) throws -> Int {
    let root = try CBORValue(decoding: bytes)
    var sum = 0
    let issuerSigned = root["documents"]!.arrayValue![0]["issuerSigned"]!
    for entry in issuerSigned["nameSpaces"]!.mapValue! {
      for item in entry.value.arrayValue! {
        let decoded = try CBORValue(decoding: item.taggedValue(24)!.bytesValue!)
        sum &+= decoded["digestID"]!.intValue! &+ decoded["elementIdentifier"]!.textValue!.utf8.count
        sum &+= decoded["random"]!.bytesValue!.count
        _ = decoded["elementValue"]!
      }
    }
    let payload = try CBORValue(decoding: issuerSigned["issuerAuth"]!.arrayValue![2].bytesValue!)
    let mso = try CBORValue(decoding: payload.taggedValue(24)!.bytesValue!)
    sum &+= mso["valueDigests"]!.mapValue!.entries[0].value.mapValue!.count
    return sum
  }

  func encode() throws -> Int {
    trees.reduce(0) { $0 &+ $1.encoded.count }
  }

  func encodeDeterministic() throws -> Int? {
    try trees.reduce(0) { try $0 &+ $1.deterministicEncoding().count }
  }

  func lookup() -> Int? {
    switch workload {
    case .records:
      return trees[0].arrayValue!.reduce(0) { sum, record in
        guard case .double(let value) = record["score"]! else { return sum }
        return sum &+ Int(truncatingIfNeeded: value.bitPattern)
      }
    case .coseMaps:
      return trees.reduce(0) { $0 &+ $1.mapValue![1]!.intValue! }
    default:
      return nil
    }
  }

  func itemCount() -> Int {
    trees.reduce(0) { $0 + Self.count($1) }
  }

  static func count(_ value: CBORValue) -> Int {
    switch value {
    case .array(let elements): 1 + elements.reduce(0) { $0 + count($1) }
    case .map(let map): 1 + map.reduce(0) { $0 + count($1.key) + count($1.value) }
    case .tagged(_, let inner): 1 + count(inner)
    default: 1
    }
  }
}
