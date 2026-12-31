import Testing

@testable import CBOR

/// RFC 8949 Appendix F.1: items that are not well-formed.
@Suite struct RFC8949WellFormednessTests {
  static let endOfInputInAHead = [
    "18", "19", "1a", "1b", "19 01", "1a 01 02", "1b 01 02 03 04 05 06 07", "38", "58", "78", "98", "9a 01 ff 00", "b8", "d8", "f8",
    "f9 00", "fa 00 00", "fb 00 00 00",
  ]
  static let stringsWithShortData = [
    "41", "61", "5a ff ff ff ff 00", "5b ff ff ff ff ff ff ff ff 01 02 03", "7a ff ff ff ff 00", "7b 7f ff ff ff ff ff ff ff 01 02 03",
  ]
  static let unclosedDefiniteItems = ["81", "81 81 81 81 81 81 81 81 81", "82 00", "a1", "a2 01 02", "a1 00", "a2 00 00 00"]
  static let tagWithoutContent = ["c0"]
  static let unclosedIndefiniteStrings = ["5f 41 00", "7f 61 00"]
  static let unclosedIndefiniteContainers = [
    "9f", "9f 01 02", "bf", "bf 01 02 01 02", "81 9f", "9f 80 00", "9f 9f 9f 9f 9f ff ff ff ff", "9f 81 9f 81 9f 9f ff ff ff",
  ]
  static let reservedAdditionalInformation = [
    "1c", "1d", "1e", "3c", "3d", "3e", "5c", "5d", "5e", "7c", "7d", "7e", "9c", "9d", "9e", "bc", "bd", "be", "dc", "dd", "de", "fc",
    "fd", "fe",
  ]
  static let reservedTwoByteSimpleValues = ["f8 00", "f8 01", "f8 18", "f8 1f"]
  static let chunksOfTheWrongType = ["5f 00 ff", "5f 21 ff", "5f 61 00 ff", "5f 80 ff", "5f a0 ff", "5f c0 00 ff", "5f e0 ff", "7f 41 00 ff"]
  static let chunksNotDefinite = ["5f 5f 41 00 ff ff", "7f 7f 61 00 ff ff"]
  static let breakOutsideAnIndefiniteItem = ["ff"]
  static let breakInADefiniteItem = ["81 ff", "82 00 ff", "a1 ff", "a1 ff 00", "a1 00 ff", "a2 00 00 ff", "9f 81 ff", "9f 82 9f 81 9f 9f ff ff ff ff"]
  static let breakInAValuePosition = ["bf 00 ff", "bf 00 00 00 ff"]
  static let indefiniteLengthOnIntegersAndTags = ["1f", "3f", "df"]

  static let all: [String] =
    endOfInputInAHead + stringsWithShortData + unclosedDefiniteItems + tagWithoutContent + unclosedIndefiniteStrings
    + unclosedIndefiniteContainers + reservedAdditionalInformation + reservedTwoByteSimpleValues + chunksOfTheWrongType
    + chunksNotDefinite + breakOutsideAnIndefiniteItem + breakInADefiniteItem + breakInAValuePosition + indefiniteLengthOnIntegersAndTags

  /// Examples that also break a validity rule, which the decoder meets first.
  static let alsoInvalid: [String: CBORError] = ["bf 01 02 01 02": .duplicateMapKey]

  /// Each is cut short or broken however it goes on.
  @Test(arguments: all)
  func isRejected(item: String) {
    let error = #expect(throws: CBORError.self) { try CBORValue(decoding: hex(item.filter { $0 != " " })) }
    if let expected = Self.alsoInvalid[item] {
      #expect(error == expected)
    } else {
      #expect(error == .truncated || error?.isMalformed == true, "\(item) threw \(String(describing: error))")
    }
  }

  @Test func theListHasEveryExample() {
    #expect(Self.all.count == 94)
  }

  @Test(arguments: ["00 00", "f6 ff", "80 00", "5f 41 00 ff 00", "9f ff 00"])
  func trailingBytesAreRejected(item: String) {
    #expect(throws: CBORError.trailingBytes) { try CBORValue(decoding: hex(item.filter { $0 != " " })) }
  }

  /// The two-byte form of a simple value from 32 on is well-formed.
  @Test func twoByteSimpleValueFrom32IsAccepted() throws {
    #expect(try CBORValue(decoding: hex("f820")) == .simple(32))
  }
}
