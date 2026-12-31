#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// A CBOR map: entries in wire order when decoded, in insertion order when
/// built, and encoded in that order.
///
/// Keys are unique under ``CBORValue``'s equality (RFC 8949 §5.6.1) and may be
/// any value that holds no `.raw` item, whose bytes the map cannot compare.
///
/// Not a `Collection`: an `Int` index would take `map[1]` away from the COSE
/// label lookup it means. Equality ignores the order, as §5.6.1 does; the
/// encoding keeps it, so compare ``entries`` to tell two orders apart.
public struct CBORMap: Hashable, Sendable, Sequence {
  /// One key and its value.
  public struct Entry: Hashable, Sendable {
    /// The entry's key, unique in its map.
    public let key: CBORValue
    /// The entry's value.
    public let value: CBORValue
  }

  /// The entries in the order the map holds them.
  public private(set) var entries: [Entry] = []
  /// Built once a map outgrows ``indexThreshold`` entries; a scan is faster below it.
  private var positions: [CBORValue: Int]?

  private static var indexThreshold: Int { 8 }

  /// An empty map.
  public init() {}

  init(minimumCapacity: Int) {
    entries.reserveCapacity(minimumCapacity)
  }

  /// A map of `entries` in the order given, appended one by one; throws as
  /// ``append(_:_:)`` does.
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

  /// The number of entries.
  public var count: Int { entries.count }
  /// Whether the map has no entries.
  public var isEmpty: Bool { entries.isEmpty }
  /// The keys in the order the map holds them.
  public var keys: [CBORValue] { entries.map(\.key) }

  /// The value of the key equal to `key` under ``CBORValue``'s equality, or
  /// `nil` if the map has none. A scan up to 8 entries, a hash lookup beyond.
  public subscript(key: CBORValue) -> CBORValue? {
    position(of: key).map { entries[$0].value }
  }

  private func position(of key: CBORValue) -> Int? {
    if let positions { return positions[key] }
    switch key {
    case .array, .map, .tagged:
      // Comparing nested keys walks them at every level; a hash rules most out first.
      let hash = key.hashValue
      return entries.firstIndex { $0.key.hashValue == hash && $0.key == key }
    default:
      return entries.firstIndex { $0.key == key }
    }
  }

  /// Adds an entry after the others.
  ///
  /// Throws ``CBORError/duplicateMapKey`` if the map already holds a key equal
  /// to `key` (so `.float(1)` after `.double(1)` throws), and
  /// ``CBORError/unsupportedMapKey`` if `key` is or holds a `.raw` item. The
  /// map is unchanged when it throws.
  public mutating func append(_ key: CBORValue, _ value: CBORValue) throws(CBORError) {
    try Self.validate(key)
    try appendUnchecked(key, value)
  }

  /// For keys that cannot hold a `.raw` item, such as the decoder's.
  mutating func appendUnchecked(_ key: CBORValue, _ value: CBORValue) throws(CBORError) {
    guard position(of: key) == nil else {
      throw .duplicateMapKey
    }
    entries.append(Entry(key: key, value: value))
    if positions != nil {
      positions![key] = entries.count - 1
    } else if entries.count > Self.indexThreshold {
      var index = [CBORValue: Int](minimumCapacity: entries.count * 2)
      for (position, entry) in entries.enumerated() { index[entry.key] = position }
      positions = index
    }
  }

  private static func validate(_ key: CBORValue) throws(CBORError) {
    guard !key.holdsRaw else {
      throw .unsupportedMapKey
    }
  }

  /// Iterates over ``entries``.
  public func makeIterator() -> IndexingIterator<[Entry]> {
    entries.makeIterator()
  }

  /// Whether both maps hold the same pairs, in any order (§5.6.1).
  public static func == (lhs: CBORMap, rhs: CBORMap) -> Bool {
    lhs.count == rhs.count && lhs.entries.allSatisfy { rhs[$0.key] == $0.value }
  }

  /// Hashes the pairs independently of their order, as ``==(_:_:)`` compares them.
  public func hash(into hasher: inout Hasher) {
    var pairs = 0
    for entry in entries {
      var pairHasher = Hasher()
      pairHasher.combine(entry)
      pairs ^= pairHasher.finalize()
    }
    hasher.combine(count)
    hasher.combine(pairs)
  }
}

extension CBORValue {
  fileprivate var holdsRaw: Bool {
    switch self {
    case .raw: true
    case .array(let elements): elements.contains { $0.holdsRaw }
    case .map(let map): map.contains { $0.key.holdsRaw || $0.value.holdsRaw }
    case .tagged(_, let content): content.holdsRaw
    default: false
    }
  }
}

extension CBORMap: ExpressibleByDictionaryLiteral {
  /// A map whose entries keep the order they are written in. Traps on a
  /// duplicate key or a key that holds a `.raw` item, as a mistake in the
  /// source.
  public init(dictionaryLiteral elements: (CBORValue, CBORValue)...) {
    self.init(literal: elements)
  }
}
