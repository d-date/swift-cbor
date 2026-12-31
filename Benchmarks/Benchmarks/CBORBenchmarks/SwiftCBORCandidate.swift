import SwiftCBOR

struct SwiftCBORCandidate: Candidate {
  static let name = "SwiftCBOR"

  // Maps keep no order. The key sort and float shortening it applies by default are the
  // deterministic mode, so plain encoding turns both off.
  static var strict: CBOROptions { CBOROptions(rejectDuplicateMapKeys: true) }
  static var plain: CBOROptions {
    CBOROptions(
      shouldSortMapKeys: false,
      useShortestFloatEncoding: false,
      useShortestIntegerEncoding: true
    )
  }

  enum Failure: Error { case unexpected }

  let workload: Workload
  let inputs: [[UInt8]]
  let trees: [CBOR]

  init(_ workload: Workload, _ buffers: [[UInt8]]) throws {
    self.workload = workload
    inputs = buffers
    trees = try buffers.map { try Self.decodeTree($0) }
  }

  static func decodeTree(_ bytes: [UInt8]) throws -> CBOR {
    guard let value = try CBOR.decode(bytes, options: strict) else { throw Failure.unexpected }
    return value
  }

  func decode() throws -> Int {
    switch workload {
    case .mdoc:
      return try Self.readMdoc(inputs[0])
    case .coseMaps:
      var total = 0
      for input in inputs {
        guard case .map(let map) = try Self.decodeTree(input) else { throw Failure.unexpected }
        total &+= map.count
      }
      return total
    default:
      switch try Self.decodeTree(inputs[0]) {
      case .array(let elements): return elements.count
      case .byteString(let data): return data.count
      default: return 0
      }
    }
  }

  static func readMdoc(_ bytes: [UInt8]) throws -> Int {
    let root = try decodeTree(bytes)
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
        let decoded = try decodeTree(bytes)
        guard case .unsignedInt(let id)? = decoded["digestID"],
          case .utf8String(let identifier)? = decoded["elementIdentifier"],
          case .byteString(let random)? = decoded["random"], decoded["elementValue"] != nil
        else { throw Failure.unexpected }
        sum &+= Int(id) &+ identifier.utf8.count &+ random.count
      }
    }
    guard case .byteString(let payloadBytes) = auth[2],
      case .tagged(_, .byteString(let msoBytes)) = try decodeTree(payloadBytes)
    else { throw Failure.unexpected }
    let mso = try decodeTree(msoBytes)
    guard case .map(let digests)? = mso["valueDigests"],
      case .map(let inner)? = digests.values.first
    else { throw Failure.unexpected }
    return sum &+ inner.count
  }

  func encode() throws -> Int {
    trees.reduce(0) { $0 &+ $1.encode(options: Self.plain).count }
  }

  func encodeDeterministic() throws -> Int? {
    trees.reduce(0) { $0 &+ $1.encode(options: CBOROptions()).count }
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
