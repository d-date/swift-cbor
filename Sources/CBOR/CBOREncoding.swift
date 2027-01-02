#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

extension CBORValue {
  /// The item with definite lengths and the shortest argument encodings, map entries in the order the map holds them, ``float(_:)`` in 4 bytes, ``double(_:)`` in 8 and ``raw(_:)`` items as they are.
  ///
  /// O(n) in the encoded size. ``preferredEncoding`` writes floats in their shortest width instead.
  public var encoded: Data {
    let size = size(.encoded)
    return Self.makeData(size: size) { base in
      var writer = CBORWriter(base)
      // Only the deterministic form throws.
      try! write(to: &writer, form: .encoded)
      precondition(writer.offset == size, "The sizing pass and the writing pass disagree")
    }
  }

  /// The item in preferred serialization (RFC 8949 §4.1): definite lengths, the shortest arguments, floating-point numbers in the shortest of 2, 4 and 8 bytes that keeps the value, map entries in the order the map holds them and ``raw(_:)`` items as they are.
  ///
  /// O(n) in the encoded size.
  ///
  /// A NaN keeps its sign and payload, so it takes a shorter width only when the low bits that width drops are zero. Tags are written as they are: a bignum (tag 2 or 3) keeps its leading zeros and is not rewritten as an integer, as §3.4.3 would have a protocol that uses bignums do. ``deterministicEncoding()`` differs only in sorting the keys of every map and checking ``raw(_:)`` items, so it is as long whenever it does not throw. Apart from rules that a tag's own definition adds, bytes are in this form when `try CBORValue(decoding: bytes).preferredEncoding == bytes`.
  public var preferredEncoding: Data {
    let size = size(.preferred)
    return Self.makeData(size: size) { base in
      var writer = CBORWriter(base)
      // Only the deterministic form throws.
      try! write(to: &writer, form: .preferred)
      precondition(writer.offset == size, "The sizing pass and the writing pass disagree")
    }
  }

  /// The item in Core Deterministic Encoding (RFC 8949 §4.2.1): shortest arguments, floating-point numbers in the shortest of 2, 4 and 8 bytes that keeps the value, and the keys of every map sorted by the bytewise lexicographic order of their own deterministic encodings.
  ///
  /// O(n) in the encoded size, plus the sort of each map's keys.
  ///
  /// Tags are written as they are: a bignum (tag 2 or 3) keeps its leading zeros and is not made an integer. Apart from rules that a tag's own definition adds, such as those of §3.4.3 for bignums, bytes are in this encoding when `try CBORValue(decoding: bytes).deterministicEncoding() == bytes`.
  ///
  /// - Returns: The item in Core Deterministic Encoding.
  /// - Throws: ``CBORError/notDeterministic`` if a ``raw(_:)`` item is not itself in this form, and ``CBORError/nestingTooDeep`` if one nests deeper than ``CBORDecodingOptions/defaultMaxDepth``, the depth it is read back at to check it.
  public func deterministicEncoding() throws(CBORError) -> Data {
    var failure: CBORError?
    let size = size(.deterministic)
    let output = Self.makeData(size: size) { base in
      // The room for the positions of map entries, shared by every level of nesting: 32 entries on the stack (1,024 bytes on a 64-bit platform), moved to the heap if the maps open at once hold more.
      withUnsafeTemporaryAllocation(of: (key: Range<Int>, entry: Range<Int>).self, capacity: 32) { spans in
        var writer = CBORWriter(base)
        writer.spans = spans
        defer { if writer.spansOnHeap { writer.spans.deallocate() } }
        do throws(CBORError) {
          try write(to: &writer, form: .deterministic)
          precondition(writer.offset == size, "The sizing pass and the writing pass disagree")
        } catch {
          failure = error
        }
      }
    }
    if let failure { throw failure }
    return output
  }

  /// `Data` of `size` bytes that `fill` writes completely.
  ///
  /// Past a page the bytes are not zeroed first, which `Data(count:)` would do.
  private static func makeData(size: Int, fill: (UnsafeMutablePointer<UInt8>) -> Void) -> Data {
    guard size > 0 else {
      var scratch: UInt8 = 0
      fill(&scratch)
      return Data()
    }
    guard size >= 4096 else {
      var output = Data(count: size)
      output.withUnsafeMutableBytes { fill($0.baseAddress!.assumingMemoryBound(to: UInt8.self)) }
      return output
    }
    let base = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
    fill(base)
    return Data(bytesNoCopy: base, count: size, deallocator: .custom { pointer, _ in pointer.deallocate() })
  }

  /// Which encoding `size` and `write` produce.
  ///
  /// All three write the shortest arguments and definite lengths; they differ in float widths, map order and ``raw(_:)`` checking only.
  private enum Form {
    case encoded  // `.float` in 4 bytes, `.double` in 8
    case preferred  // floats in the shortest width that keeps the value
    case deterministic  // preferred, with every map sorted and every `.raw` checked
  }

  /// The number of bytes `write` produces, which sorting keys does not change.
  ///
  /// The children of a map that is not sorted take the same `form`, never a fixed one, here and in `write`: `CBORWriter` does not check its bounds, so a float sized narrower than it is written runs past the buffer.
  ///
  /// - Returns: The number of bytes `write` produces.
  private func size(_ form: Form) -> Int {
    switch self {
    case .unsigned(let value), .negative(let value):
      Self.headSize(value)
    case .bytes(let value):
      Self.headSize(UInt64(value.count)) + value.count
    case .text(let value):
      Self.headSize(UInt64(value.utf8.count)) + value.utf8.count
    case .array(let elements):
      // Indices rather than an iterator, which would retain the storage.
      elements.indices.reduce(Self.headSize(UInt64(elements.count))) { $0 + elements[$1].size(form) }
    case .map(let map):
      map.entries.indices.reduce(Self.headSize(UInt64(map.count))) {
        $0 + map.entries[$1].key.size(form) + map.entries[$1].value.size(form)
      }
    case .tagged(let tag, let value):
      Self.headSize(tag) + value.size(form)
    case .simple(let value):
      Self.headSize(UInt64(value.rawValue))
    case .bool, .null, .undefined:
      1
    case .float(let value):
      form == .encoded ? 5 : (Self.halfBits(of: value) == nil ? 5 : 3)
    case .double(let value):
      if form != .encoded, let narrow = Self.single(exactly: value) {
        Self.halfBits(of: narrow) == nil ? 5 : 3
      } else {
        9
      }
    case .raw(let item):
      item.bytes.count
    }
  }

  private static func headSize(_ argument: UInt64) -> Int {
    if argument < 24 {
      1
    } else if argument <= UInt8.max {
      2
    } else if argument <= UInt16.max {
      3
    } else if argument <= UInt32.max {
      5
    } else {
      9
    }
  }

  /// Writes the `size(form)` bytes of the item.
  ///
  /// The children of a map that is not sorted take the same `form`, never a fixed one, as in `size`.
  private func write(to output: inout CBORWriter, form: Form) throws(CBORError) {
    switch self {
    case .unsigned(let value):
      output.writeHead(majorType: 0, argument: value)
    case .negative(let n):
      output.writeHead(majorType: 1, argument: n)
    case .bytes(let value):
      output.writeHead(majorType: 2, argument: UInt64(value.count))
      value.withUnsafeBytes { output.copy($0) }
    case .text(let value):
      output.writeHead(majorType: 3, argument: UInt64(value.utf8.count))
      if value.utf8.withContiguousStorageIfAvailable({ output.copy(UnsafeRawBufferPointer($0)) }) == nil {
        for byte in value.utf8 { output.append(byte) }
      }
    case .array(let elements):
      output.writeHead(majorType: 4, argument: UInt64(elements.count))
      for index in elements.indices {
        try elements[index].write(to: &output, form: form)
      }
    case .map(let map):
      output.writeHead(majorType: 5, argument: UInt64(map.count))
      // A map of one entry or none is in order as it is written.
      if form == .deterministic, map.count > 1 {
        try Self.writeSorted(map, to: &output)
      } else {
        for index in map.entries.indices {
          try map.entries[index].key.write(to: &output, form: form)
          try map.entries[index].value.write(to: &output, form: form)
        }
      }
    case .tagged(let tag, let value):
      output.writeHead(majorType: 6, argument: tag)
      try value.write(to: &output, form: form)
    case .simple(let value):
      output.writeHead(majorType: 7, argument: UInt64(value.rawValue))
    case .bool(let value):
      output.append(value ? 0xF5 : 0xF4)
    case .null:
      output.append(0xF6)
    case .undefined:
      output.append(0xF7)
    case .float(let value):
      form == .encoded ? Self.writeSingle(value, to: &output) : Self.writeShortest(value, to: &output)
    case .double(let value):
      if form == .encoded {
        output.append(0xFB)
        output.appendBigEndian(value.bitPattern)
      } else if let narrow = Self.single(exactly: value) {
        Self.writeShortest(narrow, to: &output)
      } else {
        output.append(0xFB)
        output.appendBigEndian(value.bitPattern)
      }
    case .raw(let item):
      if form == .deterministic {
        guard try CBORValue(decoding: item.bytes).deterministicEncoding() == item.bytes else {
          throw .notDeterministic
        }
      }
      item.bytes.withUnsafeBytes { output.copy($0) }
    }
  }

  /// Writes the entries of `map` with their keys in bytewise order of the keys' encodings: written as they come, then moved if they are out of order.
  ///
  /// Where each entry was written goes in the room that ``deterministicEncoding()`` sets aside for the whole encoding, after the entries of the maps this one is nested in, and the room is given back once the entries are in order. When the room is too small it moves to a heap allocation twice as large or more, which the rest of the encoding keeps.
  private static func writeSorted(_ map: CBORMap, to output: inout CBORWriter) throws(CBORError) {
    let start = output.offset
    let first = output.spansInUse
    output.reserveSpans(map.count)
    defer { output.spansInUse = first }
    for index in map.entries.indices {
      let begin = output.offset
      try map.entries[index].key.write(to: &output, form: .deterministic)
      let keyEnd = output.offset
      try map.entries[index].value.write(to: &output, form: .deterministic)
      // Read the room again: a map nested in the key or the value may have moved it.
      output.spans.initializeElement(at: first + index, to: (begin..<keyEnd, begin..<output.offset))
    }
    sort(UnsafeMutableBufferPointer(rebasing: output.spans[first..<first + map.count]), from: start, in: output)
  }

  /// Moves the entries that `spans` locates after `start` in `output` into the order of their keys' encodings, if they are out of it.
  ///
  /// It is a function of its own, kept out of line, so that the frame `writeSorted(_:to:)` keeps on the stack at each level of nesting holds nothing the sort needs.
  @inline(never)
  private static func sort(_ spans: UnsafeMutableBufferPointer<(key: Range<Int>, entry: Range<Int>)>, from start: Int, in output: CBORWriter) {
    let bytes = UnsafeRawBufferPointer(start: output.base, count: output.offset)
    func precedes(_ a: Range<Int>, _ b: Range<Int>) -> Bool {
      let common = min(a.count, b.count)
      for index in 0..<common where bytes[a.lowerBound + index] != bytes[b.lowerBound + index] {
        return bytes[a.lowerBound + index] < bytes[b.lowerBound + index]
      }
      return a.count < b.count
    }
    guard spans.count > 1, (1..<spans.count).contains(where: { precedes(spans[$0].key, spans[$0 - 1].key) }) else { return }
    var sorted = spans  // the pointer, not the elements
    sorted.sort { precedes($0.key, $1.key) }
    move(sorted, from: start, in: output)
  }

  /// Writes the entries that `sorted` locates after `start` in `output` back from `start`, in the order of `sorted`.
  ///
  /// The copy of the entries that they are read from is a temporary allocation, which the standard library puts on the stack up to 1,024 bytes and on the heap beyond. It is made here rather than in `writeSorted(_:to:)`, whose frame stays on the stack at each level of nesting.
  @inline(never)
  private static func move(_ sorted: UnsafeMutableBufferPointer<(key: Range<Int>, entry: Range<Int>)>, from start: Int, in output: CBORWriter) {
    withUnsafeTemporaryAllocation(byteCount: output.offset - start, alignment: 1) { original in
      original.copyMemory(from: UnsafeRawBufferPointer(start: output.base + start, count: output.offset - start))
      var cursor = start
      for index in sorted.indices {
        let entry = sorted[index].entry
        output.copy(at: cursor, UnsafeRawBufferPointer(rebasing: original[entry.lowerBound - start..<entry.upperBound - start]))
        cursor += entry.count
      }
    }
  }

  private static func writeSingle(_ value: Float, to output: inout CBORWriter) {
    output.append(0xFA)
    output.appendBigEndian(value.bitPattern)
  }

  private static func writeShortest(_ value: Float, to output: inout CBORWriter) {
    if let half = halfBits(of: value) {
      output.append(0xF9)
      output.appendBigEndian(half)
    } else {
      writeSingle(value, to: &output)
    }
  }

  /// The binary32 with exactly the value of `value` (NaN payload included), or `nil` if there is none.
  ///
  /// A NaN is narrowed by its bits, because converting a signaling NaN through `Float(_:)` quiets it.
  private static func single(exactly value: Double) -> Float? {
    guard value.isNaN else {
      let narrow = Float(value)
      return Double(narrow).bitPattern == value.bitPattern ? narrow : nil
    }
    let bits = value.bitPattern
    guard bits & 0x1FFF_FFFF == 0 else { return nil }
    let sign = UInt32(bits >> 63) << 31
    return Float(bitPattern: sign | 0x7F80_0000 | UInt32(truncatingIfNeeded: bits >> 29) & 0x7F_FFFF)
  }

  /// The binary16 with exactly the value of `value` (NaN payload included), or `nil` if there is none.
  private static func halfBits(of value: Float) -> UInt16? {
    let bits = value.bitPattern
    let sign = UInt16(bits >> 31) << 15
    let exponent = Int(bits >> 23) & 0xFF
    let mantissa = bits & 0x7F_FFFF
    switch exponent {
    case 0xFF:
      guard mantissa & 0x1FFF == 0 else { return nil }
      return sign | 0x7C00 | UInt16(mantissa >> 13)
    case 0:
      return mantissa == 0 ? sign : nil
    default:
      let power = exponent - 127
      if power >= -14 {
        guard power <= 15, mantissa & 0x1FFF == 0 else { return nil }
        return sign | UInt16(power + 15) << 10 | UInt16(mantissa >> 13)
      }
      // A binary16 subnormal is a multiple of 2^-24.
      guard power >= -24 else { return nil }
      let significand = 1 << 23 | mantissa
      let shift = UInt32(-power - 1)
      guard significand & (1 << shift - 1) == 0 else { return nil }
      return sign | UInt16(significand >> shift)
    }
  }
}

/// Writes into a buffer that `size(_:)` has sized exactly.
private struct CBORWriter {
  let base: UnsafeMutablePointer<UInt8>
  var offset = 0
  /// The room that ``CBORValue/deterministicEncoding()`` sets aside for where the entries of the maps being sorted were written; empty in the other forms.
  var spans = UnsafeMutableBufferPointer<(key: Range<Int>, entry: Range<Int>)>(start: nil, count: 0)
  /// How many of `spans`, from the start, the maps being written hold.
  var spansInUse = 0
  /// Whether `spans` is a heap allocation of the writer's own, which ``CBORValue/deterministicEncoding()`` deallocates.
  var spansOnHeap = false

  init(_ base: UnsafeMutablePointer<UInt8>) {
    self.base = base
  }

  /// Takes `count` more of `spans`, first moving the ones in use to a heap allocation twice as large or more if the rest is too small.
  @inline(__always)
  mutating func reserveSpans(_ count: Int) {
    if count > spans.count - spansInUse { growSpans(count) }
    spansInUse += count
  }

  /// Moves the ones of `spans` in use to a heap allocation with room for `count` more, twice as large as `spans` or more.
  ///
  /// It is kept out of line, so that `reserveSpans(_:)`, which every sorted map calls, is a comparison and an addition.
  @inline(never)
  mutating func growSpans(_ count: Int) {
    let larger = UnsafeMutableBufferPointer<(key: Range<Int>, entry: Range<Int>)>.allocate(capacity: Swift.max(2 * spans.count, spansInUse + count))
    if spansInUse > 0 { larger.baseAddress!.initialize(from: spans.baseAddress!, count: spansInUse) }
    if spansOnHeap { spans.deallocate() }
    spans = larger
    spansOnHeap = true
  }

  mutating func append(_ byte: UInt8) {
    base[offset] = byte
    offset += 1
  }

  mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
    UnsafeMutableRawPointer(base + offset).storeBytes(of: value.bigEndian, as: T.self)
    offset += MemoryLayout<T>.size
  }

  mutating func copy(_ bytes: UnsafeRawBufferPointer) {
    copy(at: offset, bytes)
    offset += bytes.count
  }

  func copy(at position: Int, _ bytes: UnsafeRawBufferPointer) {
    guard let source = bytes.baseAddress else { return }
    UnsafeMutableRawPointer(base + position).copyMemory(from: source, byteCount: bytes.count)
  }

  mutating func writeHead(majorType: UInt8, argument: UInt64) {
    let type = majorType << 5
    if argument < 24 {
      append(type | UInt8(argument))
    } else if argument <= UInt8.max {
      append(type | 24)
      append(UInt8(argument))
    } else if argument <= UInt16.max {
      append(type | 25)
      appendBigEndian(UInt16(argument))
    } else if argument <= UInt32.max {
      append(type | 26)
      appendBigEndian(UInt32(argument))
    } else {
      append(type | 27)
      appendBigEndian(argument)
    }
  }
}
