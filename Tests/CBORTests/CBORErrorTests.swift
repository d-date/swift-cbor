import Foundation
import Testing

@testable import CBOR

/// Each case of `CBORError`, thrown by the input its documentation names.
@Suite struct CBORErrorTests {
  private func decode(_ item: String, _ options: CBORDecodingOptions = CBORDecodingOptions()) throws(CBORError) {
    _ = try CBORValue(decoding: hex(item.filter { $0 != " " }), options: options)
  }

  /// Cut short in a head, in a string, in a counted array or map, before a break, and in a length beyond `Int`.
  @Test(arguments: ["", "19 01", "62 61", "82 00", "a1 00", "9f 01", "7f 61 61", "5b ff ff ff ff ff ff ff ff 00", "7b 80 00 00 00 00 00 00 00"])
  func truncated(item: String) {
    #expect(throws: CBORError.truncated) { try decode(item) }
  }

  /// Reserved additional information, an indefinite integer and tag, a stray break, a wrong chunk, a two-byte simple below 32.
  @Test(arguments: ["1c", "fe", "1f", "df", "ff", "81 ff", "bf 00 ff", "5f 61 00 ff", "7f 7f 61 00 ff ff", "f8 10"])
  func malformed(item: String) {
    let error = #expect(throws: CBORError.self) { try decode(item) }
    #expect(error?.isMalformed == true, "\(item) threw \(String(describing: error))")
  }

  @Test(arguments: ["62 c3 28", "a1 61 ff 00", "7f 61 c3 61 a9 ff"])
  func invalidUTF8(item: String) {
    #expect(throws: CBORError.invalidUTF8) { try decode(item) }
  }

  @Test func duplicateMapKey() throws {
    #expect(throws: CBORError.duplicateMapKey) { try decode("a2 01 00 01 00") }
    #expect(throws: CBORError.duplicateMapKey) { try decode("a2 f9 3c00 00 fa 3f800000 00") }
    var map: CBORMap = [.float(1): 0]
    #expect(throws: CBORError.duplicateMapKey) { try map.append(.double(1), 1) }
  }

  @Test func nestingTooDeep() {
    #expect(throws: CBORError.nestingTooDeep) { try decode("81 81 80", CBORDecodingOptions(maxDepth: 2)) }
    #expect(throws: CBORError.nestingTooDeep) { try decode("c1 c1 00", CBORDecodingOptions(maxDepth: 2)) }
  }

  @Test(arguments: ["5f ff", "7f ff", "9f ff", "bf ff"])
  func indefiniteLengthNotAllowed(item: String) {
    #expect(throws: CBORError.indefiniteLengthNotAllowed) { try decode(item, CBORDecodingOptions(allowsIndefiniteLength: false)) }
  }

  @Test func trailingBytes() {
    #expect(throws: CBORError.trailingBytes) { try decode("00 00") }
    #expect(throws: CBORError.trailingBytes) { try CBORRawItem(hex("f6f6")) }
  }

  @Test func notDeterministic() throws {
    let unsorted = try CBORRawItem(hex("a2 02 00 01 00".filter { $0 != " " }))
    #expect(throws: CBORError.notDeterministic) { try CBORValue.raw(unsorted).deterministicEncoding() }
  }

  @Test func unsupportedMapKey() throws {
    var map = CBORMap()
    let item = try CBORRawItem(hex("01"))
    #expect(throws: CBORError.unsupportedMapKey) { try map.append(.raw(item), 1) }
    #expect(throws: CBORError.unsupportedMapKey) { try map.append([.raw(item)], 1) }
  }
}
