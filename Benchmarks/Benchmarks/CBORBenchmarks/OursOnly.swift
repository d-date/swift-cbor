import CBOR

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// Workloads of swift-cbor alone, for paths the comparison with other libraries does not reach: checking the records workload as a `CBORRawItem`, and decoding its records as a CBOR Sequence that arrives 4 KiB at a time.
func registerOursOnly() {
  /// Built on first use, as `Lazy` builds a candidate.
  final class Inputs {
    lazy var records = Data(Fixtures.buffers(for: .records)[0])
    lazy var sequence = Data(try! CBORValue(decoding: records).arrayValue!.map(\.encoded).joined())
  }
  let inputs = Inputs()
  let name = OursCandidate.name
  register("6-rawitem/decode/\(name)") {
    let checked = try CBORRawItem(inputs.records).bytes.count
    guard checked == inputs.records.count else { throw WrongLength() }
    return checked
  }
  register("7-sequence-4KiB/decode/\(name)") {
    let bytes = inputs.sequence
    var decoder = CBORSequenceDecoder()
    var items = 0
    var start = 0
    while start < bytes.count {
      let end = min(start + 4096, bytes.count)
      decoder.append(bytes[start..<end])
      while try decoder.next() != nil { items += 1 }
      start = end
    }
    guard items == Workload.records.expectation.decoded, decoder.bufferedByteCount == 0 else { throw WrongLength() }
    return items
  }
}
