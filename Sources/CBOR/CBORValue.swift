#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// One CBOR data item (RFC 8949), as decoded or as built for encoding.
///
/// The cases are fixed for every 1.x release, because RFC 8949's data model is closed: new kinds of data arrive as tags and simple values, which ``tagged(_:_:)`` and ``simple(_:)`` already carry. A `switch` over a value may therefore list every case without a `default`; `@frozen` keeps that true when the module is built for distribution (library evolution).
///
/// Decoding maps each item to the case of its major type. A half-precision float decodes to ``float(_:)``, which holds every binary16 value exactly; the decoder never yields ``raw(_:)``.
///
/// Equality and hashing are those of the generic data model (§5.6.1), so a map holds no two keys the RFC calls duplicates: ``float(_:)`` and ``double(_:)`` compare by number, so `.float(1) == .double(1)` and `0.0 == -0.0`, and a NaN equals any NaN with the same sign and significand; maps compare as sets of pairs; ``text(_:)`` compares by UTF-8 bytes rather than Swift's canonical equivalence. Integers stay apart from floats: `.unsigned(1) != .float(1)`. Equal values can differ on the wire; compare ``encoded`` to tell them apart.
///
/// Tags 2 and 3 stay tags, as in the basic generic data model (§3.4.3): a bignum is not the integer of its value, so `.tagged(2, .bytes(Data([5])))` is not `5`, a map can hold both as keys, and `2(h'0005')` is a third key.
///
/// An integer literal is an `Int64`, so the integers of major types 0 and 1 beyond its range, up to `2^64 - 1` and down to `-2^64`, are written with ``unsigned(_:)`` and ``negative(_:)`` or a typed integer; see ``init(integerLiteral:)``.
@frozen
public enum CBORValue: Sendable {
  /// Major type 0: a non-negative integer.
  case unsigned(UInt64)
  /// Major type 1: the integer `-1 - n`.
  case negative(UInt64)
  /// Major type 2: a byte string, its chunks joined if it had indefinite length.
  case bytes(Data)
  /// Major type 3: a text string, its chunks joined if it had indefinite length.
  case text(String)
  /// Major type 4: an array.
  case array([CBORValue])
  /// Major type 5: a map.
  case map(CBORMap)
  /// Major type 6: the tag number and the item it tags.
  indirect case tagged(UInt64, CBORValue)
  /// Major type 7: a simple value other than `false`, `true`, `null` and `undefined`, which have cases of their own.
  case simple(CBORSimpleValue)
  /// Simple values 20 (`false`) and 21 (`true`).
  case bool(Bool)
  /// Simple value 22.
  case null
  /// Simple value 23.
  case undefined
  /// A half- or single-precision float.
  ///
  /// ``encoded`` writes it as a single, 5 bytes with the initial byte; ``deterministicEncoding()`` as a half, 3 bytes, when that keeps the value. ``preferredEncoding`` writes it as ``deterministicEncoding()`` does.
  case float(Float)
  /// A double-precision float.
  ///
  /// ``encoded`` writes it as a double, 9 bytes with the initial byte; ``deterministicEncoding()`` as the shortest of half, single and double (3, 5 or 9 bytes) that keeps the value. ``preferredEncoding`` writes it as ``deterministicEncoding()`` does.
  case double(Double)
  /// One item already encoded, written out as it is.
  ///
  /// It equals only a ``raw(_:)`` with the same bytes, outside §5.6.1; see ``CBORRawItem``. The decoder never yields this.
  case raw(CBORRawItem)
}

extension CBORValue {
  /// The integer as major type 0 or 1, whichever CBOR uses for it, so that the same number is always the same value whatever Swift type it came from.
  ///
  /// Traps outside `-2^64...UInt64.max`, as `UInt64(_:)` does outside its range.
  ///
  /// - Parameter value: The integer, of any integer type.
  public init(_ value: some BinaryInteger) {
    self = value < 0 ? .negative(UInt64(value.magnitude - 1)) : .unsigned(UInt64(value))
  }

  /// The integer of an ``unsigned(_:)``; `nil` for every other case, ``negative(_:)`` included.
  public var uint64Value: UInt64? {
    guard case .unsigned(let value) = self else { return nil }
    return value
  }

  /// The integer of an ``unsigned(_:)`` or ``negative(_:)`` that fits in `Int64`; `nil` for one that does not and for every other case, so `.double(1).int64Value` is `nil`.
  public var int64Value: Int64? {
    switch self {
    case .unsigned(let value): Int64(exactly: value)
    case .negative(let n): n <= UInt64(Int64.max) ? -1 - Int64(n) : nil
    default: nil
    }
  }

  /// The integer of an ``unsigned(_:)`` or ``negative(_:)`` that fits in `Int`; `nil` for one that does not and for every other case, so `.double(1).intValue` is `nil`.
  public var intValue: Int? {
    int64Value.flatMap { Int(exactly: $0) }
  }

  /// The number of a ``float(_:)``, converted exactly, or of a ``double(_:)``; `nil` for every other case, integers included, so `.unsigned(1).doubleValue` is `nil`.
  ///
  /// A signalling NaN ``float(_:)`` comes back quiet, as converting it to `Double` sets the quiet bit.
  public var doubleValue: Double? {
    switch self {
    case .float(let value): Double(value)
    case .double(let value): value
    default: nil
    }
  }

  /// The string of a ``text(_:)``; `nil` for every other case.
  public var textValue: String? {
    guard case .text(let value) = self else { return nil }
    return value
  }

  /// The bytes of a ``bytes(_:)``; `nil` for every other case, ``raw(_:)`` included.
  public var bytesValue: Data? {
    guard case .bytes(let value) = self else { return nil }
    return value
  }

  /// The elements of an ``array(_:)``; `nil` for every other case.
  public var arrayValue: [CBORValue]? {
    guard case .array(let value) = self else { return nil }
    return value
  }

  /// The map of a ``map(_:)``; `nil` for every other case.
  public var mapValue: CBORMap? {
    guard case .map(let value) = self else { return nil }
    return value
  }

  /// The value of a ``bool(_:)``; `nil` for every other case, ``null`` included.
  public var boolValue: Bool? {
    guard case .bool(let value) = self else { return nil }
    return value
  }

  /// The content of a ``tagged(_:_:)`` that carries `tag`; `nil` for another tag and for every other case.
  ///
  /// Only the outermost tag is read: `.tagged(1, .tagged(2, 0)).taggedValue(2)` is `nil`.
  ///
  /// - Parameter tag: The tag number to match.
  /// - Returns: The tagged content, or `nil` for another tag and for every other case.
  public func taggedValue(_ tag: UInt64) -> CBORValue? {
    guard case .tagged(tag, let value) = self else { return nil }
    return value
  }

  /// Text-keyed map lookup; `nil` when this is not a map or has no such key.
  ///
  /// Other keys go through ``mapValue``, so that `value[0]` does not compile rather than reading as an array index that answers `nil`.
  ///
  /// - Parameter key: The text of the key to look up.
  /// - Returns: The value of the key, or `nil` when this is not a map or has no such key.
  public subscript(key: String) -> CBORValue? {
    mapValue?[.text(key)]
  }
}

extension CBORValue: ExpressibleByIntegerLiteral {
  /// The integer as ``unsigned(_:)`` or ``negative(_:)``, as ``init(_:)`` makes it.
  ///
  /// The literal is an `Int64`, so one outside `Int64.min...Int64.max` does not compile, and neither does `CBORValue(18446744073709551615)`, which Swift reads as that literal. Write such integers with a case or with a typed value given to ``init(_:)``:
  ///
  /// ```swift
  /// let largest: CBORValue = .unsigned(18_446_744_073_709_551_615)  // 2^64 - 1
  /// let smallest: CBORValue = .negative(UInt64.max)  // -2^64, as -1 - n
  /// let belowInt64: CBORValue = .negative(9_223_372_036_854_775_808)  // -2^63 - 1
  /// let typed = CBORValue(18_446_744_073_709_551_615 as UInt64)
  /// ```
  ///
  /// - Parameter value: The integer literal.
  public init(integerLiteral value: Int64) {
    self.init(value)
  }
}

extension CBORValue: ExpressibleByStringLiteral {
  /// A ``text(_:)``.
  ///
  /// - Parameter value: The string literal.
  public init(stringLiteral value: String) {
    self = .text(value)
  }
}

extension CBORValue: ExpressibleByBooleanLiteral {
  /// A ``bool(_:)``.
  ///
  /// - Parameter value: The Boolean literal.
  public init(booleanLiteral value: Bool) {
    self = .bool(value)
  }
}

extension CBORValue: ExpressibleByArrayLiteral {
  /// An ``array(_:)``.
  ///
  /// - Parameter elements: The array's elements, in order.
  public init(arrayLiteral elements: CBORValue...) {
    self = .array(elements)
  }
}

extension CBORValue: ExpressibleByDictionaryLiteral {
  /// A ``map(_:)`` whose entries keep the order they are written in.
  ///
  /// Traps on a duplicate key or a key that holds a ``raw(_:)`` item, as a mistake in the source.
  ///
  /// - Parameter elements: The map's keys and values.
  public init(dictionaryLiteral elements: (CBORValue, CBORValue)...) {
    self = .map(CBORMap(literal: elements))
  }
}

extension CBORValue: Hashable {
  /// Equality of the generic data model (§5.6.1), as the type describes it.
  ///
  /// - Parameters:
  ///   - lhs: A value to compare.
  ///   - rhs: Another value to compare.
  /// - Returns: Whether the two values are equal.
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

  /// Hashes what ``==(_:_:)`` compares, so equal values hash alike.
  ///
  /// - Parameter hasher: The hasher to combine the value into.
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
    /// The sign and the significand placed where binary64 keeps it.
    case nan(FloatingPointSign, UInt64)
  }

  /// A float as §5.6.1 compares it.
  ///
  /// `Double`'s own equality and hashing already take `-0.0` for `0.0`; a NaN is read from its bits, since converting a signalling one would quiet it.
  private var number: Number? {
    // Erratum 8589 to RFC 8949 adds the sign bit to NaN key equivalence.
    switch self {
    case .float(let value) where value.isNaN: .nan(value.sign, UInt64(value.bitPattern & 0x7F_FFFF) << 29)
    case .float(let value): .value(Double(value))
    case .double(let value) where value.isNaN: .nan(value.sign, value.bitPattern & 0xF_FFFF_FFFF_FFFF)
    case .double(let value): .value(value)
    default: nil
    }
  }
}

/// A simple value (major type 7) that has no case of its own in ``CBORValue``: 0...19 and 32...255.
///
/// 20...23 are ``CBORValue/bool(_:)``, ``CBORValue/null`` and ``CBORValue/undefined``, and 24...31 cannot be encoded (RFC 8949 §3.3).
public struct CBORSimpleValue: RawRepresentable, Hashable, Sendable {
  /// The simple value's number: 0...19 or 32...255.
  public let rawValue: UInt8

  /// The simple value numbered `rawValue`, or `nil` for 20...31.
  ///
  /// - Parameter rawValue: The simple value's number.
  public init?(rawValue: UInt8) {
    guard !(20...31).contains(rawValue) else { return nil }
    self.rawValue = rawValue
  }
}

extension CBORSimpleValue: ExpressibleByIntegerLiteral {
  /// The simple value numbered `value`.
  ///
  /// Traps for 20...31, as a mistake in the source.
  ///
  /// - Parameter value: The simple value's number.
  public init(integerLiteral value: UInt8) {
    guard let simple = Self(rawValue: value) else {
      preconditionFailure("\(value) is not a simple value of its own")
    }
    self = simple
  }
}

/// Bytes that hold exactly one well-formed CBOR item, for ``CBORValue/raw(_:)``: an item received and kept as it came, such as a COSE protected header or an mdoc SessionTranscript whose exact bytes both ends hash.
///
/// The initializer checks the bytes, so ``CBORValue/encoded`` writes a raw item as it is and still produces one well-formed item.
///
/// Equality and hashing compare the bytes, outside the data model's equality (§5.6.1): two encodings of one value are different raw items, and a raw item equals no other case of ``CBORValue``.
public struct CBORRawItem: Hashable, Sendable {
  /// The item's encoding, as given to ``init(_:options:)``.
  public let bytes: Data

  /// Keeps a copy of `bytes` once they are exactly one item that ``CBORValue/init(decoding:options:)`` would accept under `options`.
  ///
  /// The item is checked where it lies, without building a ``CBORValue``.
  ///
  /// - Parameters:
  ///   - bytes: The encoding of the one item to keep.
  ///   - options: The decoding options to check the item under.
  /// - Throws: As decoding does: ``CBORError/truncated`` for empty bytes, ``CBORError/trailingBytes`` for more than one item.
  public init(
    _ bytes: some ContiguousBytes,
    options: CBORDecodingOptions = CBORDecodingOptions()
  ) throws(CBORError) {
    // Check the copy, not the caller's buffer: memory another writer can change
    // (a mapped file, shared memory) could otherwise differ between the check
    // and the copy.
    let copy = bytes.withUnsafeBytes { Data($0) }
    try withBytes(of: copy) { (buffer) throws(CBORError) in
      var decoder = CBORValueDecoder(data: buffer, options: options)
      try decoder.skip()
      guard decoder.offset == buffer.count else { throw .trailingBytes }
    }
    self.bytes = copy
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
