import CBOR
import Foundation

func hex(_ string: String) -> Data {
  precondition(string.count % 2 == 0, "hex literal has an odd number of digits")
  var bytes = Data(capacity: string.count / 2)
  var index = string.startIndex
  while index < string.endIndex {
    let next = string.index(index, offsetBy: 2)
    guard let byte = UInt8(string[index..<next], radix: 16) else {
      preconditionFailure("hex literal contains a non-hex digit: \(string[index..<next])")
    }
    bytes.append(byte)
    index = next
  }
  return bytes
}

extension CBORError {
  /// Whether this is `.malformed`, whatever its message says.
  var isMalformed: Bool {
    guard case .malformed = self else { return false }
    return true
  }
}
