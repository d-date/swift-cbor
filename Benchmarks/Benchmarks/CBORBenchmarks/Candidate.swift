/// One library measured through its own value-tree API on one workload: bytes to a tree, and a
/// tree to bytes. A candidate holds only the data of its workload, so a benchmark process does
/// not carry the others.
protocol Candidate {
  static var name: String { get }
  init(_ workload: Workload, _ buffers: [[UInt8]]) throws

  /// Decodes the workload; the mdoc workload also decodes every tag 24 payload, as a reader does.
  /// Returns a number that depends on the decoded content.
  func decode() throws -> Int
  /// Encodes the tree decoded from the workload's bytes; returns the output length.
  func encode() throws -> Int
  /// Core deterministic encoding, or `nil` where the library has none.
  func encodeDeterministic() throws -> Int?
  /// Looks one key up in every decoded map; `nil` where the workload has no maps to search.
  func lookup() -> Int?
  /// The number of items in the decoded workload, for checking that libraries read the same data.
  func itemCount() -> Int
}
