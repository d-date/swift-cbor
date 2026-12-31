import Foundation

/// A CBOR map: entries in wire order when decoded, in insertion order when
/// built, and encoded in that order.
///
/// Keys are unique (RFC 8949 §5.6) and are integers, byte strings, text
/// strings, booleans or `null`. Floating-point keys are refused because Swift's
/// `==` holds a NaN equal to nothing, so a repeated NaN would get past the
/// duplicate check. ISO/IEC 18013-5 and COSE key nothing by the other kinds.
///
/// Not a `Collection`: an `Int` index would take `map[1]` away from the COSE
/// label lookup it means. Equality compares the entries in order, as their
/// encodings do; the same entries in another order are a different map.
public struct CBORMap: Hashable, Sendable, Sequence {
  public struct Entry: Hashable, Sendable {
    public let key: CBORValue
    public let value: CBORValue
  }

  public private(set) var entries: [Entry] = []
  private var positions: [CBORValue: Int] = [:]

  public init() {}

  public init(_ entries: some Sequence<(CBORValue, CBORValue)>) throws(CBORError) {
    for (key, value) in entries {
      try append(key, value)
    }
  }

  /// Duplicate or unusable keys in a literal are a mistake in the source.
  init(literal entries: [(CBORValue, CBORValue)]) {
    do {
      try self.init(entries)
    } catch {
      preconditionFailure("Invalid CBOR map literal: \(error)")
    }
  }

  public var count: Int { entries.count }
  public var isEmpty: Bool { entries.isEmpty }
  public var keys: [CBORValue] { entries.map(\.key) }

  public subscript(key: CBORValue) -> CBORValue? {
    positions[key].map { entries[$0].value }
  }

  public mutating func append(_ key: CBORValue, _ value: CBORValue) throws(CBORError) {
    try Self.validate(key)
    guard positions[key] == nil else {
      throw .invalidFormat("Duplicate map key")
    }
    positions[key] = entries.count
    entries.append(Entry(key: key, value: value))
  }

  private static func validate(_ key: CBORValue) throws(CBORError) {
    switch key {
    case .unsigned, .negative, .bytes, .text, .bool, .null:
      return
    case .float, .double:
      throw .invalidFormat("Floating-point map keys are not accepted")
    case .array, .map, .tagged, .simple, .undefined, .raw:
      throw .invalidFormat("Map key must be an integer, a byte or text string, a boolean or null")
    }
  }

  public func makeIterator() -> IndexingIterator<[Entry]> {
    entries.makeIterator()
  }

  public static func == (lhs: CBORMap, rhs: CBORMap) -> Bool {
    lhs.entries == rhs.entries
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(entries)
  }
}

extension CBORMap: ExpressibleByDictionaryLiteral {
  public init(dictionaryLiteral elements: (CBORValue, CBORValue)...) {
    self.init(literal: elements)
  }
}
