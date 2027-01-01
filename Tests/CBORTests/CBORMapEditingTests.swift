import Foundation
import Testing

@testable import CBOR

@Suite struct CBORMapEditingTests {
  /// A map for each way a map finds a key: up to 8 keys that are not arrays,
  /// maps or tags; a key that is one; and more than 8 entries. Each holds
  /// `.float(1): "f"` second.
  static let maps: [CBORMap] = [
    [0: 0, .float(1): "f", "k": 2],
    [0: 0, .float(1): "f", [0]: 2, [0: 0]: 3, .tagged(1, 0): 4],
    [0: 0, .float(1): "f", 2: 2, 3: 3, 4: 4, 5: 5, 6: 6, 7: 7, 8: 8, [9]: 9],
  ]

  static let one = try! CBORRawItem(hex("01"))

  // MARK: updateValue

  @Test(arguments: maps)
  func anUpdateReplacesTheValueAndKeepsTheKey(original: CBORMap) throws {
    var map = original

    #expect(try map.updateValue("g", forKey: .double(1)) == "f")

    #expect(map[.float(1)] == "g")
    #expect(map.keys == original.keys)
    #expect(map.keys[1].encoded == hex("fa3f800000"))
    for entry in original.entries where entry.key != .float(1) { #expect(map[entry.key] == entry.value) }
    #expect(throws: CBORError.duplicateMapKey) { try map.append(.double(1), 0) }
    #expect(original[.float(1)] == "f")
    #expect(indexMatchesEntries(map))
  }

  @Test func anUpdatedMapEncodesItsOwnKey() throws {
    var map: CBORMap = [0: 0, .float(1): "f", "k": 2]
    try map.updateValue("g", forKey: .double(1))
    // {0: 0, 1.0: "g", "k": 2}, the key still a single-precision float.
    #expect(CBORValue.map(map).encoded == hex("a30000fa3f8000006167616b02"))
  }

  @Test(arguments: maps)
  func anUpdateOfANewKeyAppendsIt(original: CBORMap) throws {
    var map = original

    #expect(try map.updateValue("n", forKey: [1, 2]) == nil)

    #expect(map.keys == original.keys + [[1, 2]])
    #expect(map[[1, 2]] == "n")
    for entry in original.entries { #expect(map[entry.key] == entry.value) }
    #expect(throws: CBORError.duplicateMapKey) { try map.append([1, 2], 0) }
    #expect(original[[1, 2]] == nil)
    #expect(indexMatchesEntries(map))
  }

  @Test(arguments: maps)
  func aRawKeyIsRefusedAndNeverFound(original: CBORMap) {
    var map = original
    for key in [CBORValue.raw(Self.one), [.raw(Self.one)]] {
      #expect(throws: CBORError.unsupportedMapKey) { try map.updateValue(1, forKey: key) }
      #expect(map.removeValue(forKey: key) == nil)
    }
    #expect(CBORValue.map(map).encoded == CBORValue.map(original).encoded)
    #expect(indexMatchesEntries(map))
  }

  // MARK: removeValue

  @Test(arguments: maps)
  func aRemovalKeepsTheOthersInOrder(original: CBORMap) throws {
    for position in [0, original.count / 2, original.count - 1] {
      var map = original
      let removed = original.entries[position]
      var rest = original.entries
      rest.remove(at: position)

      #expect(map.removeValue(forKey: removed.key) == removed.value)

      #expect(map.entries == rest)
      #expect(CBORValue.map(map).encoded == CBORValue.map(try CBORMap(rest.map { ($0.key, $0.value) })).encoded)
      #expect(map[removed.key] == nil)
      #expect(map.removeValue(forKey: removed.key) == nil)
      for entry in rest {
        #expect(map[entry.key] == entry.value)
        #expect(throws: CBORError.duplicateMapKey) { try map.append(entry.key, 0) }
      }
      #expect(indexMatchesEntries(map))
      #expect(original[removed.key] == removed.value)

      try map.append(removed.key, "back")
      #expect(map.keys == rest.map(\.key) + [removed.key])
      #expect(map[removed.key] == "back")
      #expect(indexMatchesEntries(map))
    }
  }

  @Test func aRemovedEntryIsNotEncoded() {
    var small: CBORMap = [0: 0, .float(1): "f", "k": 2]
    small.removeValue(forKey: .double(1))
    // {0: 0, "k": 2}
    #expect(CBORValue.map(small).encoded == hex("a20000616b02"))

    var large = Self.maps[2]
    large.removeValue(forKey: 0)
    // {1.0: "f", 2: 2, 3: 3, 4: 4, 5: 5, 6: 6, 7: 7, 8: 8, [9]: 9}
    #expect(CBORValue.map(large).encoded == hex("a9 fa3f800000 6166 0202 0303 0404 0505 0606 0707 0808 8109 09".filter { $0 != " " }))
  }

  @Test(arguments: maps)
  func removingAnAbsentKeyChangesNothing(original: CBORMap) {
    var map = original
    for key: CBORValue in [1, "f", [1, 2], .tagged(2, 0)] {
      #expect(map.removeValue(forKey: key) == nil)
    }
    #expect(CBORValue.map(map).encoded == CBORValue.map(original).encoded)
    #expect(indexMatchesEntries(map))
  }

  /// From 9 entries to 8 and back, with and without an array among the keys.
  @Test(arguments: [CBORValue(8), [8]])
  func aMapShrinksPastTheIndexAndGrowsBack(last: CBORValue) throws {
    var map = try CBORMap((0..<8).map { (CBORValue($0), CBORValue($0)) } + [(last, CBORValue(8))])

    #expect(map.removeValue(forKey: 3) == 3)
    #expect(map.keys == [0, 1, 2, 4, 5, 6, 7, last])
    #expect(map[last] == 8)
    #expect(map[7] == 7)
    #expect(map[3] == nil)
    #expect(throws: CBORError.duplicateMapKey) { try map.append(last, 0) }
    #expect(indexMatchesEntries(map))

    try map.append(3, "back")
    #expect(map.keys == [0, 1, 2, 4, 5, 6, 7, last, 3])
    #expect(map[3] == "back")
    #expect(map[last] == 8)
    #expect(indexMatchesEntries(map))

    #expect(map.removeValue(forKey: last) == 8)
    #expect(map.keys == [0, 1, 2, 4, 5, 6, 7, 3])
    #expect(map[3] == "back")
    #expect(indexMatchesEntries(map))
  }

  @Test func removingTheOnlyContainerKeyLeavesAPlainMap() throws {
    var map: CBORMap = [0: 0, [1]: 1, "a": 2]

    #expect(map.removeValue(forKey: [1]) == 1)

    #expect(map.keys == [0, "a"])
    #expect(map["a"] == 2)
    #expect(map[[1]] == nil)
    #expect(throws: CBORError.duplicateMapKey) { try map.append("a", 0) }
    #expect(indexMatchesEntries(map))

    try map.append(.tagged(1, [1]), 3)
    #expect(map[.tagged(1, [1])] == 3)
    #expect(map[[1]] == nil)
    #expect(indexMatchesEntries(map))
  }

  // MARK: Model

  /// Keys other than arrays, maps and tags. 1.0, 0.0 and NaN are written in
  /// both float widths, so 12 of the 15 differ.
  static let plainKeys: [CBORValue] = [
    .float(1), .double(1), .double(0), .float(-0.0), .float(.nan), .double(.nan), 0, 1, -1, 2, "a", "b",
    .bytes(Data("a".utf8)), true, .null,
  ]
  /// Arrays, maps and tags, with equal ones written in both float widths.
  static let containerKeys: [CBORValue] = [
    [1], [.float(1)], [.double(1)], [1: 2], .tagged(1, 0), .tagged(1, .float(2)), .tagged(1, .double(2)),
  ]
  static let rawKeys: [CBORValue] = [.raw(one), [.raw(one)]]
  static let keys = plainKeys + containerKeys + rawKeys

  /// Random appends, updates, removals and lookups, on a map and on copies
  /// of it mutated apart, each checked against a list of pairs. A map starts
  /// with up to 12 entries, either side of the 8 beyond which it indexes its
  /// keys, and every other sequence draws no array, map or tag key, so that a
  /// map also outgrows 8 entries without one.
  @Test func editsMatchAListOfPairs() throws {
    var random = SplitMix64(state: 0x00C0_FFEE)
    for sequence in 0..<2_000 {
      let keys = sequence.isMultiple(of: 2) ? Self.plainKeys + Self.rawKeys : Self.keys
      let size = Int.random(in: 0...12, using: &random)
      var model: [(key: CBORValue, value: CBORValue)] = []
      for key in Self.plainKeys.shuffled(using: &random) where model.count < size {
        if !model.contains(where: { $0.key == key }) { model.append((key, "start")) }
      }
      var maps = [try CBORMap(model.map { ($0.key, $0.value) })]
      var models = [model]
      for step in 0..<16 {
        if maps.count < 3, Int.random(in: 0..<8, using: &random) == 0 {
          maps.append(maps[maps.count - 1])
          models.append(models[models.count - 1])
        }
        let lane = Int.random(in: 0..<maps.count, using: &random)
        let key = keys.randomElement(using: &random)!
        let value = CBORValue(step)
        let holdsRaw = Self.rawKeys.contains(key)
        let position = holdsRaw ? nil : models[lane].firstIndex { $0.key == key }
        switch Int.random(in: 0..<4, using: &random) {
        case 0:
          if holdsRaw {
            try #require(throws: CBORError.unsupportedMapKey) { try maps[lane].append(key, value) }
          } else if position != nil {
            try #require(throws: CBORError.duplicateMapKey) { try maps[lane].append(key, value) }
          } else {
            try maps[lane].append(key, value)
            models[lane].append((key, value))
          }
        case 1:
          if holdsRaw {
            try #require(throws: CBORError.unsupportedMapKey) { try maps[lane].updateValue(value, forKey: key) }
          } else if let position {
            try #require(try maps[lane].updateValue(value, forKey: key) == models[lane][position].value)
            models[lane][position].value = value
          } else {
            try #require(try maps[lane].updateValue(value, forKey: key) == nil)
            models[lane].append((key, value))
          }
        case 2:
          try #require(maps[lane].removeValue(forKey: key) == position.map { models[lane][$0].value })
          if let position { models[lane].remove(at: position) }
        default:
          try #require(maps[lane][key] == position.map { models[lane][$0].value })
        }
        try check(maps[lane], matches: models[lane], lookingUp: [key] + models[lane].map { $0.key })
      }
      for (map, model) in zip(maps, models) {
        try check(map, matches: model, lookingUp: Self.keys)
        let shuffled = try CBORMap(model.shuffled(using: &random).map { ($0.key, $0.value) })
        try #require(map == shuffled)
        try #require(map.hashValue == shuffled.hashValue)
      }
    }
  }

  /// Throws at the first way `map` differs from `model`, `keys` included.
  private func check(_ map: CBORMap, matches model: [(key: CBORValue, value: CBORValue)], lookingUp keys: [CBORValue]) throws {
    // The encoding tells float widths apart, which equality does not.
    try #require(map.keys.map(\.encoded) == model.map { $0.key.encoded })
    try #require(map.entries.map(\.value) == model.map { $0.value })
    let misread = keys.filter { key in map[key] != model.first { $0.key == key }?.value }
    try #require(misread == [])
    try #require(indexMatchesEntries(map))
  }
}

/// SplitMix64, so that every run draws the same sequence.
private struct SplitMix64: RandomNumberGenerator {
  var state: UInt64

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

/// Whether the map's private index is the one it would have built by
/// appending its entries one by one: positions beyond 8 entries, else the
/// hashes once a key is an array, a map or a tag, else none.
///
/// The index is not observable but for speed, so this reads it by reflection.
private func indexMatchesEntries(_ map: CBORMap) -> Bool {
  let lookup = Mirror(reflecting: map).descendant("lookup")!
  let table = Mirror(reflecting: lookup).children.first
  let keys = map.keys
  if keys.count > 8 {
    let positions = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, $0) })
    return table?.label == "positions" && (table?.value as? [CBORValue: Int]) == positions
  }
  let hasContainer = keys.contains {
    switch $0 {
    case .array, .map, .tagged: true
    default: false
    }
  }
  guard hasContainer else { return table == nil && "\(lookup)" == "scan" }
  return table?.label == "hashes" && (table?.value as? [Int]) == keys.map(\.hashValue)
}
