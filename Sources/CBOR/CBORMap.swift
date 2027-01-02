#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// A CBOR map: entries in wire order when decoded, in insertion order when built, and encoded in that order.
///
/// Keys are unique under ``CBORValue``'s equality (RFC 8949 §5.6.1) and may be any value that holds no ``CBORValue/raw(_:)`` item, whose bytes the map cannot compare.
///
/// Not a `Collection`: an `Int` index would take `map[1]` away from the COSE label lookup it means. Equality ignores the order, as §5.6.1 does; the encoding keeps it, so compare ``entries`` to tell two orders apart.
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
  /// How ``subscript(_:)`` and ``append(_:_:)`` find a key.
  private var lookup = Lookup.scan

  private enum Lookup {
    /// Up to ``indexThreshold`` keys, none of them an array, a map or a tag: comparing them one by one is the fastest.
    case scan
    /// The hash of each key, in entry order, once an array, a map or a tag is a key.
    ///
    /// Comparing such keys walks them at every level, so a hash rules most out first; hashing one walks it too, so each hash is kept.
    case hashes([Int])
    /// The position of each key, once the map outgrows ``indexThreshold`` entries; a scan is faster below it.
    case positions([CBORValue: Int])
  }

  private static var indexThreshold: Int { 8 }

  /// An empty map.
  public init() {}

  init(minimumCapacity: Int) {
    entries.reserveCapacity(minimumCapacity)
  }

  /// A map of `entries` in the order given, appended one by one.
  ///
  /// - Parameter entries: The keys and values to append, in order.
  /// - Throws: As ``append(_:_:)`` does.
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

  /// The value of the key equal to `key` under ``CBORValue``'s equality, or `nil` if the map has none.
  ///
  /// A scan up to 8 entries, a hash lookup beyond.
  ///
  /// - Parameter key: The key to look up.
  /// - Returns: The value of the key equal to `key`, or `nil` if the map has none.
  public subscript(key: CBORValue) -> CBORValue? {
    position(of: key).map { entries[$0].value }
  }

  private func position(of key: CBORValue) -> Int? {
    switch lookup {
    case .positions(let positions): positions[key]
    case .hashes(let hashes): position(of: key, hash: key.hashValue, in: hashes)
    case .scan: entries.firstIndex { $0.key == key }
    }
  }

  private func position(of key: CBORValue, hash: Int, in hashes: [Int]) -> Int? {
    hashes.indices.first { hashes[$0] == hash && entries[$0].key == key }
  }

  /// Adds an entry after the others.
  ///
  /// - Parameters:
  ///   - key: The entry's key.
  ///   - value: The entry's value.
  /// - Throws: ``CBORError/duplicateMapKey`` if the map already holds a key equal to `key` (so `.float(1)` after `.double(1)` throws), and ``CBORError/unsupportedMapKey`` if `key` is or holds a ``CBORValue/raw(_:)`` item. The map is unchanged when it throws.
  public mutating func append(_ key: CBORValue, _ value: CBORValue) throws(CBORError) {
    try Self.validate(key)
    try appendUnchecked(key, value)
  }

  /// For keys that cannot hold a ``CBORValue/raw(_:)`` item, such as the decoder's.
  mutating func appendUnchecked(_ key: consuming CBORValue, _ value: consuming CBORValue) throws(CBORError) {
    // A case that changes its table first sets `lookup` to `.scan`, so that
    // the table has one owner and is not copied.
    switch lookup {
    case .positions(var positions):
      guard positions[copy key] == nil else { throw .duplicateMapKey }
      lookup = .scan
      positions[copy key] = entries.count
      lookup = .positions(positions)
    case .hashes(var hashes):
      let hash = key.hashValue
      guard position(of: key, hash: hash, in: hashes) == nil else { throw .duplicateMapKey }
      lookup = .scan
      hashes.append(hash)
      lookup = .hashes(hashes)
    case .scan:
      // `firstIndex` borrows each entry; `contains(where:)` would copy it.
      guard entries.firstIndex(where: { $0.key == key }) == nil else { throw .duplicateMapKey }
      if key.isContainer {
        // As much room as the entries have, up to the most hashes a map keeps:
        // the decoder sizes the entries to the map's count, so one allocation
        // holds them all.
        var hashes: [Int] = []
        hashes.reserveCapacity(Swift.min(entries.capacity, Self.indexThreshold))
        for entry in entries { hashes.append(entry.key.hashValue) }
        hashes.append(key.hashValue)
        lookup = .hashes(hashes)
      }
    }
    entries.append(Entry(key: key, value: value))
    if entries.count == Self.indexThreshold + 1 {
      var index = [CBORValue: Int](minimumCapacity: entries.count * 2)
      for (position, entry) in entries.enumerated() { index[entry.key] = position }
      lookup = .positions(index)
    }
  }

  /// Replaces the value of the key equal to `key` under ``CBORValue``'s equality and returns the old value, or appends the entry and returns `nil` if the map has no such key.
  ///
  /// A replaced entry keeps its position and the map's own key, as `Dictionary` does: updating a `.float(1)` key with `.double(1)` still encodes a float. Costs a lookup, as ``subscript(_:)`` does, and then an ``append(_:_:)`` for a new key.
  ///
  /// - Parameters:
  ///   - value: The value to store under `key`.
  ///   - key: The key to look up, and the new entry's key if the map has no such key.
  /// - Returns: The old value, or `nil` if the map had no such key.
  /// - Throws: ``CBORError/unsupportedMapKey`` if `key` is or holds a ``CBORValue/raw(_:)`` item; the map is unchanged when it throws.
  @discardableResult
  public mutating func updateValue(_ value: CBORValue, forKey key: CBORValue) throws(CBORError) -> CBORValue? {
    // A key that holds a `.raw` item equals no key the map holds, so `append`
    // refuses it.
    guard let position = position(of: key) else {
      try append(key, value)
      return nil
    }
    let old = entries[position].value
    entries[position] = Entry(key: entries[position].key, value: value)
    return old
  }

  /// Removes the entry whose key equals `key` under ``CBORValue``'s equality and returns its value, or returns `nil` if the map has no such key, as for a key that holds a ``CBORValue/raw(_:)`` item.
  ///
  /// The other entries keep their order.
  ///
  /// O(n): the entries after the removed one move up. While the map keeps more than 8 entries their keys are hashed again to record where they are. A map that drops to 8 entries hashes all 8 keys if one of them is an array, a map or a tag, and none otherwise.
  ///
  /// - Parameter key: The key of the entry to remove.
  /// - Returns: The removed value, or `nil` if the map has no such key.
  @discardableResult
  public mutating func removeValue(forKey key: CBORValue) -> CBORValue? {
    guard let position = position(of: key) else { return nil }
    let removed = entries.remove(at: position)
    // As in `appendUnchecked`, `lookup` is `.scan` while its table changes.
    switch lookup {
    case .positions(var positions) where entries.count > Self.indexThreshold:
      lookup = .scan
      positions[removed.key] = nil
      for index in position..<entries.count { positions[entries[index].key] = index }
      lookup = .positions(positions)
    case .positions:
      lookup = entries.contains(where: { $0.key.isContainer }) ? .hashes(entries.map(\.key.hashValue)) : .scan
    case .hashes(var hashes):
      lookup = .scan
      if entries.contains(where: { $0.key.isContainer }) {
        hashes.remove(at: position)
        lookup = .hashes(hashes)
      }
    case .scan:
      break
    }
    return removed.value
  }

  private static func validate(_ key: CBORValue) throws(CBORError) {
    guard !key.holdsRaw else {
      throw .unsupportedMapKey
    }
  }

  /// Iterates over ``entries``.
  ///
  /// - Returns: An iterator over ``entries``.
  public func makeIterator() -> IndexingIterator<[Entry]> {
    entries.makeIterator()
  }

  /// Whether both maps hold the same pairs, in any order (§5.6.1).
  ///
  /// - Parameters:
  ///   - lhs: A map to compare.
  ///   - rhs: Another map to compare.
  /// - Returns: Whether both maps hold the same pairs.
  public static func == (lhs: CBORMap, rhs: CBORMap) -> Bool {
    lhs.count == rhs.count && lhs.entries.allSatisfy { rhs[$0.key] == $0.value }
  }

  /// Hashes the pairs independently of their order, as ``==(_:_:)`` compares them.
  ///
  /// - Parameter hasher: The hasher to combine the map into.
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
  fileprivate var isContainer: Bool {
    switch self {
    case .array, .map, .tagged: true
    default: false
    }
  }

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
  /// A map whose entries keep the order they are written in.
  ///
  /// Traps on a duplicate key or a key that holds a ``CBORValue/raw(_:)`` item, as a mistake in the source.
  ///
  /// - Parameter elements: The map's keys and values.
  public init(dictionaryLiteral elements: (CBORValue, CBORValue)...) {
    self.init(literal: elements)
  }
}
