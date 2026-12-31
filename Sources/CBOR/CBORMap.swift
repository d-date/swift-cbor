#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// A CBOR map: entries in wire order when decoded, in insertion order when
/// built, and encoded in that order.
///
/// Keys are unique (RFC 8949 §5.6) and may be any value except `.raw`, floats
/// included: ``CBORValue`` compares them by bit pattern, so a repeated NaN is
/// caught like any other repeated key.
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
    if case .raw = key {
      throw .invalidFormat("A raw item cannot be a map key")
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
