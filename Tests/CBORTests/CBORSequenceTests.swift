import CBOR
import Foundation
import Testing

/// RFC 8742 CBOR Sequences, through the public API only.
@Suite struct CBORSequenceTests {
  private func sequence(_ items: String, _ options: CBORDecodingOptions = CBORDecodingOptions()) throws(CBORError) -> [CBORValue] {
    try [CBORValue](decodingSequence: hex(items.filter { $0 != " " }), options: options)
  }

  /// Every item one stream returns, feeding `bytes` in pieces of `pieceSize` and draining after each, what it threw,
  /// and what it still buffers.
  static func stream(_ bytes: Data, pieceSize: Int, options: CBORDecodingOptions = CBORDecodingOptions()) -> (
    items: [CBORValue], error: CBORError?, buffered: Int
  ) {
    var decoder = CBORSequenceDecoder(options: options)
    var items: [CBORValue] = []
    var index = bytes.startIndex
    while index < bytes.endIndex {
      let end = bytes.index(index, offsetBy: pieceSize, limitedBy: bytes.endIndex) ?? bytes.endIndex
      decoder.append(bytes[index..<end])
      index = end
      do throws(CBORError) {
        while let item = try decoder.next() { items.append(item) }
      } catch {
        return (items, error, decoder.bufferedByteCount)
      }
    }
    return (items, nil, decoder.bufferedByteCount)
  }

  // MARK: The RFC 8742 cases

  @Test func emptyBytesAreTheEmptySequence() throws {
    #expect(try sequence("") == [])
    var decoder = CBORSequenceDecoder()
    #expect(try decoder.next() == nil)
    decoder.append([UInt8]())
    #expect(try decoder.next() == nil)
    #expect(decoder.bufferedByteCount == 0)
    // The one-item entry points still call empty input truncated.
    #expect(throws: CBORError.truncated) { try CBORValue(decoding: Data()) }
    #expect(throws: CBORError.truncated) { try CBORRawItem(Data()) }
  }

  @Test func itemsBackToBackAreASequenceAndAnArrayIsOneItem() throws {
    #expect(try sequence("01") == [1])
    #expect(try sequence("01 02 03") == [1, 2, 3])
    #expect(try sequence("83 01 02 03") == [[1, 2, 3]])
    #expect(try sequence("01 82 02 03 a1 61 61 f6 9f ff 5f 41 00 ff") == [1, [2, 3], ["a": .null], [], .bytes(Data([0]))])
    // The one-item entry points still refuse a second item.
    #expect(throws: CBORError.trailingBytes) { try CBORValue(decoding: hex("010203")) }
    #expect(throws: CBORError.trailingBytes) { try CBORRawItem(hex("010203")) }
  }

  @Test func concatenatedEncodingsDecodeToTheirValues() throws {
    let values: [CBORValue] = [0, -1, .double(1.5), "a", .bytes(Data([1, 2])), [1, [2]], [1: "x"], .tagged(1, 0), .null, true]
    let bytes = values.reduce(into: Data()) { $0 += $1.encoded }
    #expect(try [CBORValue](decodingSequence: bytes) == values)
    // Concatenating sequences is a sequence.
    #expect(try [CBORValue](decodingSequence: bytes + bytes) == values + values)
  }

  /// Cut short in the last item's head, string, counted array, before a break, in a two-byte simple value; and a
  /// length beyond what the input holds or `Int` can count.
  @Test(arguments: [
    ("01 19 01", 2), ("01 62 61", 2), ("01 82 00", 2), ("01 9f 01", 2), ("01 18", 1), ("01 f8", 1),
    ("01 5b 3f ff ff ff ff ff ff ff", 9), ("01 5b ff ff ff ff ff ff ff ff", 9), ("01 9b ff ff ff ff ff ff ff ff", 9),
    ("01 bb ff ff ff ff ff ff ff ff", 9),
  ])
  func aCutLastItemThrowsTruncatedOrWaits(items: String, cut: Int) {
    let bytes = hex(items.filter { $0 != " " })
    #expect(throws: CBORError.truncated) { try [CBORValue](decodingSequence: bytes) }
    for pieceSize in [1, bytes.count] {
      let streamed = Self.stream(bytes, pieceSize: pieceSize)
      #expect(streamed.items == [1])
      #expect(streamed.error == nil)
      #expect(streamed.buffered == cut)
    }
  }

  @Test func aCutLastItemCompletesWhenItsBytesArrive() throws {
    var decoder = CBORSequenceDecoder()
    decoder.append(hex("01021901"))
    #expect(try decoder.next() == 1)
    #expect(try decoder.next() == 2)
    #expect(try decoder.next() == nil)
    #expect(decoder.bufferedByteCount == 2)
    decoder.append(hex("02"))
    #expect(try decoder.next() == 0x0102)
    #expect(try decoder.next() == nil)
    #expect(decoder.bufferedByteCount == 0)
  }

  /// A stray break, reserved additional information, a break as an array element, and a two-byte simple value below
  /// 32, each between good items.
  @Test(arguments: ["01 ff 02", "01 1c 02", "01 81 ff 02", "01 f8 10 02"])
  func aMalformedItemThrowsAndTheRestIsNotRead(items: String) throws {
    let bytes = hex(items.filter { $0 != " " })
    let error = #expect(throws: CBORError.self) { try [CBORValue](decodingSequence: bytes) }
    #expect(error?.isMalformed == true)

    var decoder = CBORSequenceDecoder()
    decoder.append(bytes)
    #expect(try decoder.next() == 1)
    let streamed = #expect(throws: CBORError.self) { try decoder.next() }
    #expect(streamed == error)
    // It keeps throwing, whatever follows, and keeps the failing item's bytes.
    decoder.append(hex("03"))
    #expect(throws: error!) { try decoder.next() }
    #expect(decoder.bufferedByteCount == bytes.count)
  }

  @Test func validityAndOptionsApplyToEachItem() throws {
    #expect(throws: CBORError.invalidUTF8) { try sequence("01 62 c3 28 02") }
    #expect(throws: CBORError.duplicateMapKey) { try sequence("01 a2 01 00 01 00") }
    #expect(throws: CBORError.indefiniteLengthNotAllowed) {
      try sequence("01 9f ff", CBORDecodingOptions(allowsIndefiniteLength: false))
    }
    // Depth counts from each item's top level, not from the sequence.
    #expect(try sequence("81 80 81 80 81 80", CBORDecodingOptions(maxDepth: 2)) == [[[]], [[]], [[]]])
    #expect(throws: CBORError.nestingTooDeep) { try sequence("81 80 81 81 80", CBORDecodingOptions(maxDepth: 2)) }
    let shallow = CBORDecodingOptions(maxDepth: 2)
    #expect(Self.stream(hex("8180818180"), pieceSize: 1, options: shallow).error == .nestingTooDeep)
    #expect(Self.stream(hex("62c32802"), pieceSize: 1).error == .invalidUTF8)
    #expect(Self.stream(hex("a201000100"), pieceSize: 1).error == .duplicateMapKey)
  }

  /// Fed one byte at a time, input that is not well-formed throws what decoding it whole throws, and input cut short
  /// waits with every byte buffered. A repeated key is found once its item ends, so an item cut short waits too.
  @Test(arguments: RFC8949WellFormednessTests.all)
  func notWellFormedInputFailsAsWhenDecodedWhole(item: String) {
    let bytes = hex(item.filter { $0 != " " })
    let whole = Result { () throws(CBORError) in try [CBORValue](decodingSequence: bytes) }
    let streamed = Self.stream(bytes, pieceSize: 1)
    #expect(streamed.items.isEmpty)
    switch whole {
    case .failure(.truncated), .failure(.duplicateMapKey):
      #expect(streamed.error == nil)
      #expect(streamed.buffered == bytes.count)
    case .failure(let error):
      #expect(streamed.error == error)
    case .success:
      Issue.record("\(item) decoded")
    }
  }

  /// Each item comes out as soon as its last byte is in, and not before.
  @Test func eachItemIsReturnedWhenItsLastByteArrives() throws {
    let items: [CBORValue] = [
      1, "abc", [1, [2, 3]], ["k": .bytes(Data(repeating: 7, count: 300))], .tagged(1, 1_700_000_000), .simple(32),
    ]
    var decoder = CBORSequenceDecoder()
    for item in items {
      let encoded = item.encoded
      for byte in encoded.dropLast() {
        decoder.append([byte])
        #expect(try decoder.next() == nil)
      }
      decoder.append([encoded.last!])
      #expect(try decoder.next() == item)
      #expect(decoder.bufferedByteCount == 0)
    }
    // Indefinite lengths too, whose end is a break.
    let indefinite = hex("9f01bf6161f6ff5f4100ff7f6161ffff")
    let streamed = Self.stream(indefinite, pieceSize: 1)
    #expect(streamed.items == [[1, ["a": .null], .bytes(Data([0])), "a"]])
    #expect(streamed.buffered == 0)
  }

  @Test(arguments: [1, 2, 3, 7, 64, 1 << 20])
  func anyPiecesGiveTheItemsOfTheWhole(pieceSize: Int) throws {
    let bytes = RFC8949AppendixATests.rows.reduce(into: Data()) { $0 += hex($1.hex) }
    let streamed = Self.stream(bytes, pieceSize: pieceSize)
    #expect(streamed.error == nil)
    #expect(streamed.buffered == 0)
    #expect(streamed.items == (try [CBORValue](decodingSequence: bytes)))
    #expect(streamed.items.count == RFC8949AppendixATests.rows.count)
  }

  /// A fault inside a counted array or map is cut short, not malformed or too deep, until the bytes could hold what it
  /// counts, as decoding it whole finds; one more byte makes it throw.
  @Test(arguments: [
    ("83 00 1c", 2, CBORError.malformed("Reserved additional information 28")),
    ("84 ff 00 02", 2, .malformed("Break outside an indefinite-length item")),
    ("a1 ff", 2, .malformed("Break outside an indefinite-length item")),
    ("84 81 81 00", 2, .nestingTooDeep),
  ])
  func aFaultBehindACountNotYetMetWaitsAsDecodingWholeDoes(items: String, maxDepth: Int, error: CBORError) throws {
    let options = CBORDecodingOptions(maxDepth: maxDepth)
    #expect(throws: CBORError.truncated) { try sequence(items, options) }
    let bytes = hex(items.filter { $0 != " " })
    var decoder = CBORSequenceDecoder(options: options)
    decoder.append(bytes)
    #expect(try decoder.next() == nil)
    #expect(decoder.bufferedByteCount == bytes.count)
    decoder.append(hex("00"))
    #expect(throws: error) { try decoder.next() }
  }

  /// A fault inside an item that has not ended, with no count in the way, throws as soon as its bytes are in, not
  /// once the item would end: nesting too deep, a break where an indefinite map's value goes, a two-byte simple value
  /// below 32, and a chunk of an indefinite-length string that is itself indefinite or of another type.
  @Test(arguments: [
    ("81 81", 1, CBORError.nestingTooDeep),
    ("82 bf 01 ff", CBORDecodingOptions.defaultMaxDepth, .malformed("Break outside an indefinite-length item")),
    ("82 f8 10", CBORDecodingOptions.defaultMaxDepth, .malformed("Simple value 16 must use the one-byte form")),
    ("5f 5f", CBORDecodingOptions.defaultMaxDepth, .malformed("Chunk of an indefinite-length string is not a definite string of its type")),
    ("5f 61", CBORDecodingOptions.defaultMaxDepth, .malformed("Chunk of an indefinite-length string is not a definite string of its type")),
  ])
  func aFaultBeforeTheItemEndsThrowsOnceItsBytesAreIn(items: String, maxDepth: Int, error: CBORError) throws {
    let options = CBORDecodingOptions(maxDepth: maxDepth)
    #expect(throws: error) { try sequence(items, options) }
    var decoder = CBORSequenceDecoder(options: options)
    decoder.append(hex(items.filter { $0 != " " }))
    #expect(throws: error) { try decoder.next() }
  }

  /// A count no input could hold waits however many bytes follow, a break among them, as a length that never arrives
  /// does: the caller's bound on ``CBORSequenceDecoder/bufferedByteCount`` ends it.
  @Test func aCountNoInputCouldHoldWaits() throws {
    var decoder = CBORSequenceDecoder()
    decoder.append(hex("9bffffffffffffffffff"))
    decoder.append(Data(repeating: 0, count: 4096))
    #expect(try decoder.next() == nil)
    #expect(decoder.bufferedByteCount == 4106)
  }

  /// Invalid text can throw before its item ends, here before the fault that ends it: `1c` comes after.
  @Test func validityCanThrowBeforeTheItemEnds() {
    #expect(throws: CBORError.invalidUTF8) { try sequence("82 62 c3 28 1c") }
    var decoder = CBORSequenceDecoder()
    decoder.append(hex("8262c3281c"))
    #expect(throws: CBORError.invalidUTF8) { try decoder.next() }
  }

  /// The decoder does not skip an item it rejects, even one whose end it found: `01 02` after it, which decode, are not
  /// read. It throws again whether bytes follow the item or the item ends the input.
  @Test(arguments: [
    ("62 c3 28 01 02", CBORError.invalidUTF8), ("62 c3 28", .invalidUTF8), ("a2 01 00 01 00", .duplicateMapKey),
  ])
  func aRejectedItemIsNotSkipped(items: String, error: CBORError) throws {
    #expect(try sequence("01 02") == [1, 2])
    let bytes = hex(items.filter { $0 != " " })
    var decoder = CBORSequenceDecoder()
    decoder.append(bytes)
    #expect(throws: error) { try decoder.next() }
    #expect(throws: error) { try decoder.next() }
    #expect(decoder.bufferedByteCount == bytes.count)
  }

  /// One item from `next()` does not mean the bytes held one item: the caller checks that none are left, which
  /// `CBORValue(decoding:)` does.
  @Test func oneItemFromNextDoesNotMeanOneItem() throws {
    let bytes = hex("a10102a10103")
    #expect(throws: CBORError.trailingBytes) { try CBORValue(decoding: bytes) }
    var decoder = CBORSequenceDecoder()
    decoder.append(bytes)
    #expect(try decoder.next() == [1: 2])
    #expect(decoder.bufferedByteCount == 3)
  }

  /// The decoder is a value: a copy reads on from where the original was, and neither sees what the other reads.
  @Test func aCopyReadsOnItsOwn() throws {
    var decoder = CBORSequenceDecoder()
    decoder.append(hex("0102"))
    var copy = decoder
    #expect(try decoder.next() == 1)
    #expect(try copy.next() == 1)
    #expect(try copy.next() == 2)
    #expect(decoder.bufferedByteCount == 1)
    #expect(copy.bufferedByteCount == 0)
  }

  // MARK: Hostile input

  /// A million one-byte items, the most items per input byte.
  @Test func aMillionOneByteItems() throws {
    let bytes = Data(repeating: 0, count: 1_000_000)
    #expect(try [CBORValue](decodingSequence: bytes).count == 1_000_000)
    var decoder = CBORSequenceDecoder()
    var count = 0
    for offset in stride(from: 0, to: bytes.count, by: 4096) {
      decoder.append(bytes[offset..<min(offset + 4096, bytes.count)])
      while try decoder.next() != nil { count += 1 }
      #expect(decoder.bufferedByteCount == 0)
    }
    #expect(count == 1_000_000)
  }

  // MARK: Callers

  /// A log that grows by appending: every whole entry, then where the good part ends, whether `next()` returns `nil`
  /// or throws at the tail. A corrupt tail behind a count not yet met, `a1 ff`, returns `nil` as a torn one does.
  @Test func aLogKeepsTheEntriesBeforeItsTail() throws {
    let entries: [CBORValue] = [["t": 1], ["t": 2], ["t": 3]]
    let good = entries.reduce(into: Data()) { $0 += $1.encoded }
    for (tail, fails) in [(hex("a1617419"), false), (hex("a1ff"), false), (hex("ff00"), true)] {
      var decoder = CBORSequenceDecoder()
      decoder.append(good + tail)
      var read: [CBORValue] = []
      do throws(CBORError) {
        while let entry = try decoder.next() { read.append(entry) }
        #expect(!fails)
      } catch {
        #expect(fails)
      }
      #expect(read == entries)
      #expect(good.count + tail.count - decoder.bufferedByteCount == good.count)
      // All or nothing in memory.
      #expect(throws: CBORError.self) { try [CBORValue](decodingSequence: good + tail) }
    }
  }

  /// Writing is concatenation with the encoders that exist; a raw item keeps its bytes.
  @Test func writeByConcatenating() throws {
    let raw = try CBORRawItem(hex("f93c00"))
    let items: [CBORValue] = [1, "a", [2: 3], .raw(raw)]
    let bytes = items.reduce(into: Data()) { $0 += $1.encoded }
    #expect(bytes == hex("016161a10203f93c00"))
    #expect(try [CBORValue](decodingSequence: bytes) == [1, "a", [2: 3], .float(1)])
    var deterministic = Data()
    for item: CBORValue in [[2: 0, 1: 0], .double(1.5)] { deterministic += try item.deterministicEncoding() }
    #expect(deterministic == hex("a201000200f93e00"))
  }

  /// RFC 8742 §4.2 suggests an array to show a sequence.
  @Test func diagnosticNotationAsAnArray() throws {
    let items = try sequence("01 02 03")
    #expect(CBORValue.array(items).description == "[1, 2, 3]")
    #expect(items.map(\.description).joined(separator: ", ") == "1, 2, 3")
  }

  @Test func resolvesNextToTheOneItemAPI() throws {
    let data = hex("0102")
    let inferred: [CBORValue] = try .init(decodingSequence: data, options: .init(maxDepth: 4))
    #expect(inferred == [1, 2])
    #expect(CBORValue.array(try .init(decodingSequence: data)) == [1, 2])
    #expect(try Array(decodingSequence: [UInt8](data)) == [CBORValue(1), CBORValue(2)])
    #expect(try data.withUnsafeBytes { try [CBORValue](decodingSequence: $0) } == [1, 2])
    #expect(try [CBORValue](decodingSequence: ContiguousArray(data)) == [1, 2])
    #expect(try [CBORValue](decodingSequence: data[1...]) == [2])
    #expect(try [CBORValue](decodingSequence: [UInt8](data)[1...]) == [2])
    var decoder = CBORSequenceDecoder(options: CBORDecodingOptions(allowsIndefiniteLength: false))
    decoder.append(data[1...])
    decoder.append(data[data.endIndex...])
    #expect(try decoder.next() == 2)
    // The error stays typed, so a catch clause can match a case.
    do {
      _ = try [CBORValue](decodingSequence: hex("ff"))
      Issue.record("ff decoded")
    } catch .malformed {
    } catch {
      Issue.record("ff threw \(error)")
    }
    let sendable: any Sendable = decoder
    _ = sendable
  }

  @Test func globalSequenceStillResolves() {
    #expect(CBORValue.countdown() == [3, 2, 1])
  }
}

/// No new member of `CBORValue` may hide `Swift.sequence(first:next:)` in a caller's extension, as one named
/// `sequence` would.
extension CBORValue {
  fileprivate static func countdown() -> [Int] {
    Array(sequence(first: 3) { $0 > 1 ? $0 - 1 : nil })
  }
}
