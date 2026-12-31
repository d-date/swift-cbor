#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// One CBOR data item (RFC 8949), as decoded or as built for encoding.
///
/// Equality and hashing are those of the generic data model (§5.6.1), so a
/// map holds no two keys the RFC calls duplicates: `.float` and `.double`
/// compare by number, so `.float(1) == .double(1)` and `0.0 == -0.0`, and a
/// NaN equals any NaN with the same significand; maps compare as sets of
/// pairs; `.text` compares by UTF-8 bytes rather than Swift's canonical
/// equivalence. Integers stay apart from floats: `.unsigned(1) != .float(1)`.
/// Equal values can differ on the wire; compare ``encoded`` to tell them
/// apart.
public enum CBORValue: Sendable {
  /// Major type 0.
  case unsigned(UInt64)
  /// Major type 1: the integer `-1 - n`.
  case negative(UInt64)
  case bytes(Data)
  case text(String)
  case array([CBORValue])
  case map(CBORMap)
  indirect case tagged(UInt64, CBORValue)
  case simple(CBORSimpleValue)
  case bool(Bool)
  case null
  case undefined
  case float(Float)
  case double(Double)
  /// One item already encoded, written out as it is. It equals only a `.raw`
  /// with the same bytes, outside §5.6.1; see ``CBORRawItem``. The decoder
  /// never yields this.
  case raw(CBORRawItem)
}

extension CBORValue {
  /// The integer as major type 0 or 1, whichever CBOR uses for it, so that the
  /// same number is always the same value whatever Swift type it came from.
  /// Traps outside `-2^64...UInt64.max`, as `UInt64(_:)` does outside its range.
  public init(_ value: some BinaryInteger) {
    self = value < 0 ? .negative(UInt64(value.magnitude - 1)) : .unsigned(UInt64(value))
  }

  public var uint64Value: UInt64? {
    guard case .unsigned(let value) = self else { return nil }
    return value
  }

  public var int64Value: Int64? {
    switch self {
    case .unsigned(let value): Int64(exactly: value)
    case .negative(let n): n <= UInt64(Int64.max) ? -1 - Int64(n) : nil
    default: nil
    }
  }

  public var intValue: Int? {
    int64Value.flatMap { Int(exactly: $0) }
  }

  public var textValue: String? {
    guard case .text(let value) = self else { return nil }
    return value
  }

  public var bytesValue: Data? {
    guard case .bytes(let value) = self else { return nil }
    return value
  }

  public var arrayValue: [CBORValue]? {
    guard case .array(let value) = self else { return nil }
    return value
  }

  public var mapValue: CBORMap? {
    guard case .map(let value) = self else { return nil }
    return value
  }

  public var boolValue: Bool? {
    guard case .bool(let value) = self else { return nil }
    return value
  }

  /// The content of the item if it carries `tag`.
  public func taggedValue(_ tag: UInt64) -> CBORValue? {
    guard case .tagged(tag, let value) = self else { return nil }
    return value
  }

  /// Text-keyed map lookup; `nil` when this is not a map or has no such key.
  /// Other keys go through ``mapValue``, so that `value[0]` does not compile
  /// rather than reading as an array index that answers `nil`.
  public subscript(key: String) -> CBORValue? {
    mapValue?[.text(key)]
  }
}

extension CBORValue: ExpressibleByIntegerLiteral {
  public init(integerLiteral value: Int64) {
    self.init(value)
  }
}

extension CBORValue: ExpressibleByStringLiteral {
  public init(stringLiteral value: String) {
    self = .text(value)
  }
}

extension CBORValue: ExpressibleByBooleanLiteral {
  public init(booleanLiteral value: Bool) {
    self = .bool(value)
  }
}

extension CBORValue: ExpressibleByArrayLiteral {
  public init(arrayLiteral elements: CBORValue...) {
    self = .array(elements)
  }
}

extension CBORValue: ExpressibleByDictionaryLiteral {
  /// Entries keep the order they are written in.
  public init(dictionaryLiteral elements: (CBORValue, CBORValue)...) {
    self = .map(CBORMap(literal: elements))
  }
}

extension CBORValue: Hashable {
  public static func == (lhs: CBORValue, rhs: CBORValue) -> Bool {
    switch (lhs, rhs) {
    case (.unsigned(let a), .unsigned(let b)): a == b
    case (.negative(let a), .negative(let b)): a == b
    case (.bytes(let a), .bytes(let b)): a == b
    case (.text(let a), .text(let b)): Self.utf8Equal(a, b)
    case (.array(let a), .array(let b)): a == b
    case (.map(let a), .map(let b)): a == b
    case (.tagged(let tagA, let a), .tagged(let tagB, let b)): tagA == tagB && a == b
    case (.simple(let a), .simple(let b)): a == b
    case (.bool(let a), .bool(let b)): a == b
    case (.null, .null), (.undefined, .undefined): true
    case (.float, .float), (.float, .double), (.double, .float), (.double, .double): lhs.number == rhs.number
    case (.raw(let a), .raw(let b)): a == b
    default: false
    }
  }

  public func hash(into hasher: inout Hasher) {
    switch self {
    case .unsigned(let value):
      hasher.combine(0 as UInt8)
      hasher.combine(value)
    case .negative(let value):
      hasher.combine(1 as UInt8)
      hasher.combine(value)
    case .bytes(let value):
      hasher.combine(2 as UInt8)
      hasher.combine(value)
    case .text(let value):
      hasher.combine(3 as UInt8)
      hasher.combine(value.utf8.count)
      var value = value
      value.withUTF8 { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
    case .array(let value):
      hasher.combine(4 as UInt8)
      hasher.combine(value)
    case .map(let value):
      hasher.combine(5 as UInt8)
      hasher.combine(value)
    case .tagged(let tag, let value):
      hasher.combine(6 as UInt8)
      hasher.combine(tag)
      hasher.combine(value)
    case .simple(let value):
      hasher.combine(7 as UInt8)
      hasher.combine(value)
    case .bool(let value):
      hasher.combine(8 as UInt8)
      hasher.combine(value)
    case .null:
      hasher.combine(9 as UInt8)
    case .undefined:
      hasher.combine(10 as UInt8)
    case .float, .double:
      hasher.combine(11 as UInt8)
      hasher.combine(number)
    case .raw(let value):
      hasher.combine(13 as UInt8)
      hasher.combine(value)
    }
  }
}

extension CBORValue {
  /// Equality of the UTF-8 bytes, which is not `String`'s canonical equivalence.
  fileprivate static func utf8Equal(_ a: String, _ b: String) -> Bool {
    let x = a.utf8
    let y = b.utf8
    guard x.count == y.count else { return false }
    return x.withContiguousStorageIfAvailable { left in
      y.withContiguousStorageIfAvailable { right in
        equalBytes(UnsafeRawBufferPointer(left), UnsafeRawBufferPointer(right))
      }
    }.flatMap { $0 } ?? x.elementsEqual(y)
  }

  private enum Number: Hashable {
    case value(Double)
    /// The significand placed where binary64 keeps it.
    case nan(UInt64)
  }

  /// A float as §5.6.1 compares it. `Double`'s own equality and hashing already
  /// take `-0.0` for `0.0`; a NaN is read from its bits, since converting a
  /// signalling one would quiet it.
  private var number: Number? {
    switch self {
    case .float(let value) where value.isNaN: .nan(UInt64(value.bitPattern & 0x7F_FFFF) << 29)
    case .float(let value): .value(Double(value))
    case .double(let value) where value.isNaN: .nan(value.bitPattern & 0xF_FFFF_FFFF_FFFF)
    case .double(let value): .value(value)
    default: nil
    }
  }
}

/// A simple value (major type 7) that has no case of its own in
/// ``CBORValue``: 0...19 and 32...255. 20...23 are `.bool`, `.null` and
/// `.undefined`, and 24...31 cannot be encoded (RFC 8949 §3.3).
public struct CBORSimpleValue: RawRepresentable, Hashable, Sendable {
  public let rawValue: UInt8

  public init?(rawValue: UInt8) {
    guard !(20...31).contains(rawValue) else { return nil }
    self.rawValue = rawValue
  }
}

extension CBORSimpleValue: ExpressibleByIntegerLiteral {
  public init(integerLiteral value: UInt8) {
    guard let simple = Self(rawValue: value) else {
      preconditionFailure("\(value) is not a simple value of its own")
    }
    self = simple
  }
}

/// Bytes that hold exactly one well-formed CBOR item, for ``CBORValue/raw(_:)``:
/// an item received and kept as it came, such as a COSE protected header or an
/// mdoc SessionTranscript whose exact bytes both ends hash.
///
/// The initializer checks the bytes, so ``CBORValue/encoded`` writes a raw item
/// as it is and still produces one well-formed item.
///
/// Equality and hashing compare the bytes, outside the data model's equality
/// (§5.6.1): two encodings of one value are different raw items, and a raw item
/// equals no other case of ``CBORValue``.
public struct CBORRawItem: Hashable, Sendable {
  /// The item's encoding, as given to ``init(_:options:)``.
  public let bytes: Data

  /// Keeps a copy of `bytes` once they are exactly one item that
  /// ``CBORValue/init(decoding:options:)`` would accept under `options`.
  ///
  /// The item is checked where it lies, without building a ``CBORValue``.
  /// Throws as decoding does: ``CBORError/truncated`` for empty bytes,
  /// ``CBORError/trailingBytes`` for more than one item.
  public init(
    _ bytes: some ContiguousBytes,
    options: CBORDecodingOptions = CBORDecodingOptions()
  ) throws(CBORError) {
    self.bytes = try withBytes(of: bytes) { (buffer) throws(CBORError) in
      var decoder = CBORValueDecoder(data: buffer, options: options)
      try decoder.skip()
      guard decoder.offset == buffer.count else { throw .trailingBytes }
      return Data(buffer)
    }
  }
}

/// Whether two buffers of the same length hold the same bytes.
package func equalBytes(_ a: UnsafeRawBufferPointer, _ b: UnsafeRawBufferPointer) -> Bool {
  guard let left = a.baseAddress, let right = b.baseAddress else { return a.count == b.count }
  var index = 0
  while index + 8 <= b.count {
    guard
      left.loadUnaligned(fromByteOffset: index, as: UInt64.self)
        == right.loadUnaligned(fromByteOffset: index, as: UInt64.self)
    else { return false }
    index += 8
  }
  while index < b.count {
    guard a[index] == b[index] else { return false }
    index += 1
  }
  return true
}
