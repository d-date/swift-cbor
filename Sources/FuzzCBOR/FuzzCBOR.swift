import CBOR
import Foundation

#if FUZZING_BUILD_MODE_UNSAFE_FOR_PRODUCTION
  @c(LLVMFuzzerTestOneInput)
#endif
public func fuzzCBOR(_ data: UnsafePointer<UInt8>, _ size: Int) -> CInt {
  let bytes = Data(bytes: data, count: size)
  _ = try? CBORValue(decoding: bytes, options: CBORDecodingOptions(maxDepth: 32, allowsIndefiniteLength: false))
  let decoded = Result { () throws(CBORError) in try CBORValue(decoding: bytes) }
  // The raw item's check walks the input without building it, and must accept what decoding does and throw what
  // it throws.
  let checked = Result { () throws(CBORError) in try CBORRawItem(bytes) }
  guard decoded.map({ _ in true }) == checked.map({ _ in true }) else {
    preconditionFailure("CBORRawItem and CBORValue(decoding:) disagree on \(bytes as NSData)")
  }
  guard case .success(let value) = decoded, case .success(let item) = checked else { return 0 }
  guard CBORValue.raw(item).encoded == bytes else {
    preconditionFailure("A raw item of \(bytes as NSData) was not written as it is")
  }
  // The raw item prints from the input, the value from its own encoding, which can differ in lengths and widths
  // only.
  guard item.description == value.description else {
    preconditionFailure("The raw item and the value of \(bytes as NSData) print differently")
  }

  let encoded = value.encoded
  guard let decoded = try? CBORValue(decoding: encoded), decoded == value, decoded.encoded == encoded else {
    preconditionFailure("Re-encoding \(bytes as NSData) did not decode to the same value")
  }

  guard let deterministic = try? value.deterministicEncoding(),
    let again = try? CBORValue(decoding: deterministic), again == value,
    (try? again.deterministicEncoding()) == deterministic
  else {
    preconditionFailure("Deterministic encoding of \(bytes as NSData) does not round-trip")
  }
  return 0
}
