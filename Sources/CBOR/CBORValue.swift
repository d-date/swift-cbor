import Foundation

/// One CBOR data item (RFC 8949), as decoded or as built for encoding.
public indirect enum CBORValue: Hashable, Sendable {
  /// Major type 0.
  case unsigned(UInt64)
  /// Major type 1: the integer `-1 - n`.
  case negative(UInt64)
  case bytes(Data)
  case text(String)
  case array([CBORValue])
  case map(CBORMap)
  case tagged(UInt64, CBORValue)
  /// A simple value other than `false`, `true`, `null` and `undefined`. The
  /// decoder yields 32...255 only, and 24...31 cannot be encoded.
  case simple(UInt8)
  case bool(Bool)
  case null
  case undefined
  case float(Float)
  case double(Double)
  /// Bytes that are already one encoded item, written out as they are. The
  /// decoder never yields this.
  case raw(Data)
}

extension CBORValue {
  /// The integer as major type 0 or 1, whichever CBOR uses for it, so that the
  /// same number is always the same value whatever Swift type it came from.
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
