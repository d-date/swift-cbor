import CBOR
import Foundation

#if FUZZING_BUILD_MODE_UNSAFE_FOR_PRODUCTION
  @c(LLVMFuzzerTestOneInput)
#endif
public func fuzzCBOR(_ data: UnsafePointer<UInt8>, _ size: Int) -> CInt {
  let bytes = Data(bytes: data, count: size)
  _ = try? CBORValue(decoding: bytes, options: CBORDecodingOptions(maxDepth: 32, allowsIndefiniteLength: false))
  let value = try? CBORValue(decoding: bytes)
  // The raw item's check walks the input without building it, and must accept exactly what decoding does.
  let item = try? CBORRawItem(bytes)
  guard (value == nil) == (item == nil) else {
    preconditionFailure("CBORRawItem and CBORValue(decoding:) disagree on \(bytes as NSData)")
  }
  guard let value, let item else { return 0 }
  guard CBORValue.raw(item).encoded == bytes else {
    preconditionFailure("A raw item of \(bytes as NSData) was not written as it is")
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
