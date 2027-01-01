import Foundation
import Testing

@testable import CBOR

/// Hostile senders cost ``CBORSequenceDecoder`` work linear in the bytes they send. The work is counted, not timed, so
/// that a slow runner or an interpreter cannot fail these: `work` adds the bytes compaction moves and the bytes the
/// scanner and the decoder read. With one-byte heads and a drain after each append, a linear decoder scans each byte
/// about once and decodes it once, so the bounds allow three times the bytes appended.
@Suite struct CBORSequenceDecoderWorkTests {
  /// A sender that sends one byte at a time costs about what one that sends the item whole does. Following or decoding
  /// the item again from its start on each byte would read about n²/2 bytes, some 8.9 million here.
  @Test func oneByteAtATimeIsLinear() throws {
    let bytes =
      hex("9f") + Data(repeating: 0x9f, count: 60) + Data(repeating: 0xff, count: 60)
      + Data(repeating: 0, count: 4 << 10) + hex("ff")
    var decoder = CBORSequenceDecoder()
    var items: [CBORValue] = []
    for byte in bytes {
      decoder.append([byte])
      while let item = try decoder.next() { items.append(item) }
    }
    #expect(items.count == 1)
    #expect(decoder.bufferedByteCount == 0)
    #expect(decoder.work <= 3 * bytes.count, "\(decoder.work)")
  }

  /// A caller that reads one item for each byte it appends, behind a backlog, does not move the backlog each round.
  /// Moving it each time would move about `rounds` times `backlog` bytes, some 82 million for the 4 KiB backlog, and
  /// moving it whenever a fixed number of bytes has been read would grow with the backlog squared.
  @Test(arguments: [4 << 10, 1 << 16])
  func appendingBehindABacklogIsLinear(backlog: Int) throws {
    let rounds = 20_000
    var decoder = CBORSequenceDecoder()
    decoder.append(Data(repeating: 0, count: backlog))
    let zero: [UInt8] = [0]
    var read = 0
    for _ in 0..<rounds {
      if try decoder.next() == 0 { read += 1 }
      decoder.append(zero)
    }
    #expect(read == rounds)
    #expect(decoder.bufferedByteCount == backlog)
    #expect(decoder.work <= 3 * (backlog + rounds), "\(decoder.work)")
  }
}
