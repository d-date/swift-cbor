#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

extension Array where Element == CBORValue {
  /// Decodes `bytes` as a CBOR Sequence (RFC 8742), zero or more items written back to back with nothing between them and nothing after the last, reading them where they are.
  ///
  /// Empty bytes are the empty sequence and decode to `[]`. Each item is read as ``CBORValue/init(decoding:options:)`` reads one under `options`, its own top level counting as depth 1.
  ///
  /// A sequence cannot tell items missing whole from its end, and bytes that happen to be well-formed, such as zero padding, decode as more items: a protocol that needs a count checks it. `01 02 03` are three items; `83 01 02 03` is one, an array.
  ///
  /// The caller bounds the size of `bytes`, as for one item: the items take what ``CBORValue/init(decoding:options:)`` documents, up to about 110 times the input, and the array 24 bytes an item, up to twice that while it grows. O(n) in the size of `bytes`. Use ``CBORSequenceDecoder`` for bytes still arriving, to hold one item at a time, or to keep the items before an error.
  ///
  /// - Parameters:
  ///   - bytes: The bytes of the sequence.
  ///   - options: The options each item is read under.
  /// - Throws: The first item that fails throws, and the items before it are not returned. A last item cut short throws ``CBORError/truncated``; no other item can be. Bytes after an item are the next item, so this never throws ``CBORError/trailingBytes``.
  @inlinable
  public init(
    decodingSequence bytes: some ContiguousBytes,
    options: CBORDecodingOptions = CBORDecodingOptions()
  ) throws(CBORError) {
    // Qualified: inside an `Array` extension, `withBytes` finds Array's own.
    self = try CBOR.withBytes(of: bytes) { (buffer) throws(CBORError) in
      try CBORValue.decodeSequence(buffer, options: options)
    }
  }
}

extension CBORValue {
  /// The decoder behind ``Swift/Array/init(decodingSequence:options:)``, which is inlined for the reason ``decode(_:options:)`` gives.
  ///
  /// One decoder reads every item, so they share one reservation budget, the input's length.
  @usableFromInline
  static func decodeSequence(_ buffer: UnsafeRawBufferPointer, options: CBORDecodingOptions) throws(CBORError) -> [CBORValue] {
    var decoder = CBORValueDecoder(data: buffer, options: options)
    var items: [CBORValue] = []
    while decoder.offset < buffer.count {
      items.append(try decoder.decode())
    }
    return items
  }
}

/// Reads a CBOR Sequence (RFC 8742) one item at a time from bytes that may still be arriving: a socket, a log that grows, a file read in pieces.
///
/// Give it bytes with ``append(_:)`` and call ``next()`` until it returns `nil`, which means the bytes so far hold no further complete item: none are left, or the last is cut short. More bytes may complete it or, as for `a1 ff`, make it throw. A sequence has no end marker, so `nil` does not mean it has ended; the caller decides that. An item that is not well-formed, is not valid (RFC 8949 §5.3) or breaks a limit of ``CBORDecodingOptions`` throws instead, and every later call throws the same error. The decoder does not skip an item it rejects: it can reject one before it has read to the item's end, and past an item that is not well-formed the next one's start cannot be known (RFC 8742 §2).
///
/// It reads a sequence, so one item from ``next()`` does not mean the bytes held one item. To read exactly one, use ``CBORValue/init(decoding:options:)``, or append every byte and check that ``bufferedByteCount`` is 0 after ``next()`` returns the item.
///
/// ```swift
/// var decoder = CBORSequenceDecoder()
/// for try await chunk in chunks {
///   // Checked before appending: this bounds the bytes not yet returned.
///   guard decoder.bufferedByteCount + chunk.count <= 1 << 20 else { throw TooLarge() }
///   decoder.append(chunk)
///   while let item = try decoder.next() { handle(item) }
/// }
/// // A sequence has no end marker: bytes left over are a last item cut short.
/// guard decoder.bufferedByteCount == 0 else { throw CBORError.truncated }
/// ```
///
/// The decoder copies the bytes it is given. ``bufferedByteCount`` counts those ``next()`` has not returned as items, so once ``next()`` returns `nil` they are the start of one item. A head can declare a length that never arrives, such as a byte string of 2^62 bytes, so the caller bounds ``bufferedByteCount`` plus each chunk before appending it, which also bounds the largest item. Returned bytes stay until ``next()`` has returned every byte or a later ``append(_:)`` moves the rest, so the buffer holds at most twice that bound. It grows by doubling and keeps its capacity, so its storage can reach about four times the bound. Finding where an item ends costs O(1) for each byte and each call, however the bytes are split, and each item is decoded once, when its last byte is in.
public struct CBORSequenceDecoder: Sendable {
  private let options: CBORDecodingOptions
  private var buffer: [UInt8] = []
  /// Where the bytes ``next()`` has not returned as items begin in `buffer`.
  ///
  /// Lowering it means they moved, which `work` counts.
  private var start = 0 {
    didSet { if start < oldValue { work &+= buffer.count - start } }
  }
  /// How far the item at `start` has been followed.
  private var scanner = ItemEndScanner()
  /// What ``next()`` threw, which it throws again.
  private var failure: CBORError?
  /// The bytes compaction moves each time it lowers `start`, plus the bytes the scanner and the decoder read, which the tests bound by the bytes appended to prove the decoder linear.
  ///
  /// The buffer's own growth is not counted: `Array` grows geometrically. Wrapping, so that it never traps.
  private(set) var work = 0

  /// A decoder with nothing buffered that reads each item under `options`, as ``CBORValue/init(decoding:options:)`` reads one.
  ///
  /// - Parameter options: The options each item is read under.
  public init(options: CBORDecodingOptions = CBORDecodingOptions()) {
    self.options = options
  }

  /// Copies `bytes` after the bytes given so far.
  ///
  /// Amortized O(n) in the size of `bytes`.
  ///
  /// - Parameter bytes: The bytes to copy.
  public mutating func append(_ bytes: some ContiguousBytes) {
    // Moving the bytes not yet returned costs no more than the bytes returned
    // since the last move, however often the caller appends.
    if start > 0, start >= buffer.count - start {
      buffer.removeFirst(start)
      start = 0
    }
    bytes.withUnsafeBytes { buffer.append(contentsOf: $0) }
  }

  /// Returns the next item.
  ///
  /// `nil` does not mean the sequence has ended, which nothing in it marks.
  ///
  /// What is not well-formed, nests too deep or has an indefinite length that ``CBORDecodingOptions/allowsIndefiniteLength`` refuses throws once the bytes up to it are in and, inside a definite-length array or map, once the bytes could hold the elements it counts; until then it returns `nil`. A repeated map key or invalid UTF-8 throws by the time the item ends. Once it throws, it throws the same error on every call. O(1) for each byte not looked at before, plus decoding the item.
  ///
  /// - Returns: The next item, or `nil` until the bytes appended complete one.
  /// - Throws: What ``CBORValue/init(decoding:options:)`` throws for the item, except that an item cut short returns `nil` rather than throwing ``CBORError/truncated``, and the bytes after the item are the rest of the sequence rather than ``CBORError/trailingBytes``: an item returned does not mean no bytes follow it.
  public mutating func next() throws(CBORError) -> CBORValue? {
    if let failure { throw failure }
    guard start < buffer.count else { return nil }
    let (start, options) = (start, options)
    let step = buffer.withUnsafeBytes {
      scanner.scan(UnsafeRawBufferPointer(rebasing: $0[start...]), options: options, reads: &work)
    }
    guard step == .decode else { return nil }
    let read = try withBytes(of: buffer) { (buffer) throws(CBORError) -> (CBORValue, Int)? in
      var decoder = CBORValueDecoder(data: UnsafeRawBufferPointer(rebasing: buffer[start...]), options: options)
      defer { work &+= decoder.offset }
      do throws(CBORError) {
        return (try decoder.decode(), decoder.offset)
      } catch .truncated {
        // Every other case depends only on bytes already read, so it holds
        // however the input goes on; this one more bytes can undo.
        return nil
      } catch {
        failure = error
        throw error
      }
    }
    scanner.reset()
    guard let (item, count) = read else {
      // The scanner saw an end the decoder did not. Reading again from the
      // item's start is slower but still right.
      assertionFailure("The scanner and the decoder disagree on where an item ends")
      return nil
    }
    self.start += count
    if self.start == buffer.count {
      buffer.removeAll(keepingCapacity: true)
      self.start = 0
    }
    return item
  }

  /// The bytes given to ``append(_:)`` that ``next()`` has not returned as items.
  ///
  /// Once ``next()`` returns `nil` they are the start of one item, and once it throws they start with the item that failed.
  public var bufferedByteCount: Int { buffer.count - start }
}

/// Follows the heads of an item as its bytes arrive, to tell when it may be decoded, so that each byte is read once however the bytes are split.
///
/// It only schedules: the decoder decides what the item is and what it throws, and anything the scanner does not follow it leaves to the decoder.
private struct ItemEndScanner: Sendable {
  enum Step { case needsMoreBytes, decode }

  /// An item begun and not yet ended.
  private enum Open: Sendable {
    /// A definite-length array or map, or a tag, with this many items left.
    case items(UInt64)
    case indefiniteArray
    case indefiniteMap(keyNext: Bool)
    /// An indefinite-length string of this major type, whose chunks come next.
    case chunks(UInt8)
  }

  /// At most ``CBORDecodingOptions/maxDepth`` entries.
  private var open: [Open] = []
  /// String content still to pass over.
  private var content: UInt64 = 0
  /// How many bytes past the item's start have been followed.
  private var scanned = 0
  /// How many bytes the decoder needs before it reads into the open arrays and maps, each of which it first checks could fit in the bytes it has.
  private var required = 0

  /// `.decode` once the item has ended, or has come to a byte the decoder rejects however the input goes on and the decoder would read that far.
  ///
  /// O(1) for each byte it has not followed before. Adds each byte it reads to `reads`.
  mutating func scan(_ bytes: UnsafeRawBufferPointer, options: CBORDecodingOptions, reads: inout Int) -> Step {
    func read(_ index: Int) -> UInt8 {
      reads &+= 1
      return bytes[index]
    }
    // A fault stays where it is, so later calls come back to it at once.
    var fault: Step { bytes.count >= required ? .decode : .needsMoreBytes }
    while true {
      if content > 0 {
        let skipped = min(content, UInt64(bytes.count - scanned))
        scanned += Int(skipped)
        content -= skipped
        guard content == 0 else { return .needsMoreBytes }
        if endItem() { return .decode }
        continue
      }
      guard scanned < bytes.count else { return .needsMoreBytes }
      let initial = read(scanned)
      let (major, info) = (initial >> 5, initial & 0x1F)
      if initial == 0xFF {
        switch open.last {
        case .indefiniteArray?, .indefiniteMap(keyNext: true)?, .chunks?: break
        default: return fault
        }
        open.removeLast()
        scanned += 1
        if endItem() { return .decode }
        continue
      }
      if case .chunks(let type)? = open.last {
        guard major == type, info != 31 else { return fault }
      } else {
        guard open.count < options.maxDepth else { return fault }
      }
      let argumentBytes: Int
      switch info {
      case 0...23: argumentBytes = 0
      case 24: argumentBytes = 1
      case 25: argumentBytes = 2
      case 26: argumentBytes = 4
      case 27: argumentBytes = 8
      case 31:
        guard options.allowsIndefiniteLength, (2...5).contains(major) else { return fault }
        scanned += 1
        open.append(major == 4 ? .indefiniteArray : major == 5 ? .indefiniteMap(keyNext: true) : .chunks(major))
        continue
      default: return fault
      }
      guard argumentBytes < bytes.count - scanned else { return .needsMoreBytes }
      var argument = argumentBytes == 0 ? UInt64(info) : 0
      for index in 0..<argumentBytes {
        argument = argument << 8 | UInt64(read(scanned + 1 + index))
      }
      // §3.3: the two-byte form of simple values 0-31 is not well-formed.
      if major == 7, info == 24, argument < 32 { return fault }
      scanned += 1 + argumentBytes
      let depth = open.count
      switch major {
      case 2, 3: content = argument
      case 4 where argument > 0:
        open.append(.items(argument))
        require(argument)
      case 5 where argument > 0:
        let (entries, overflow) = argument.multipliedReportingOverflow(by: 2)
        open.append(.items(overflow ? .max : entries))
        require(overflow ? .max : entries)
      case 6: open.append(.items(1))
      default: break
      }
      if content == 0, open.count == depth, endItem() { return .decode }
    }
  }

  /// Starts over at the next item, keeping the room `open` has grown to.
  mutating func reset() {
    open.removeAll(keepingCapacity: true)
    content = 0
    scanned = 0
    required = 0
  }

  /// Notes that the decoder reads the container just begun only once `count` bytes follow its head.
  private mutating func require(_ count: UInt64) {
    let (end, overflow) = scanned.addingReportingOverflow(Int(exactly: count) ?? .max)
    required = max(required, overflow ? .max : end)
  }

  /// Counts one item as ended, and with it each container it completes; whether that ends the top-level item.
  private mutating func endItem() -> Bool {
    while let last = open.last {
      switch last {
      case .items(let left) where left > 1:
        open[open.count - 1] = .items(left - 1)
        return false
      case .items:
        open.removeLast()
      case .indefiniteMap(let keyNext):
        open[open.count - 1] = .indefiniteMap(keyNext: !keyNext)
        return false
      case .indefiniteArray, .chunks:
        return false
      }
    }
    return true
  }
}
