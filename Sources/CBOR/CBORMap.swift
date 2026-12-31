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
    guard !key.holdsRaw else {
      throw .invalidFormat("A map key cannot hold a raw item")
    }
  }

  public func makeIterator() -> IndexingIterator<[Entry]> {
    entries.makeIterator()
  }

  public static func == (lhs: CBORMap, rhs: CBORMap) -> Bool {
    lhs.count == rhs.count && lhs.entries.allSatisfy { rhs[$0.key] == $0.value }
  }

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
  public init(dictionaryLiteral elements: (CBORValue, CBORValue)...) {
    self.init(literal: elements)
  }
}
