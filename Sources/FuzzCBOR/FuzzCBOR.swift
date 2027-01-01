import CBOR
import Foundation

#if FUZZING_BUILD_MODE_UNSAFE_FOR_PRODUCTION
  @c(LLVMFuzzerTestOneInput)
#endif
public func fuzzCBOR(_ data: UnsafePointer<UInt8>, _ size: Int) -> CInt {
  let bytes = Data(bytes: data, count: size)
  _ = try? CBORValue(decoding: bytes, options: CBORDecodingOptions(maxDepth: 32, allowsIndefiniteLength: false))
  let decoded = Result { () throws(CBORError) in try CBORValue(decoding: bytes) }
  checkSequence(bytes, decoded: decoded)
  checkStream(bytes)
  checkStream(bytes, options: CBORDecodingOptions(maxDepth: 4, allowsIndefiniteLength: false))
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

  // Preferred serialization is the deterministic encoding without the sorting, so it is as long. The diagnostic
  // notation shows map order and the sign of zero, not widths.
  let preferred = value.preferredEncoding
  guard preferred.count == deterministic.count, let back = try? CBORValue(decoding: preferred), back == value,
    back.description == value.description, back.preferredEncoding == preferred
  else {
    preconditionFailure("Preferred encoding of \(bytes as NSData) does not round-trip")
  }
  return 0
}

/// A sequence of one item is that item, and the sequence decoder fails on what the single-item one does, except
/// empty input, the empty sequence, and trailing bytes, which it reads as more items. Its items, written one after
/// another, read back.
func checkSequence(_ bytes: Data, decoded: Result<CBORValue, CBORError>) {
  let items = Result { () throws(CBORError) in try [CBORValue](decodingSequence: bytes) }
  switch (decoded, items) {
  case (.success(let value), .success(let items)) where items == [value]: break
  case (.failure(.truncated), .success(let items)) where bytes.isEmpty && items.isEmpty: break
  case (.failure(.trailingBytes), _): break
  case (.failure(let error), .failure(let other)) where error == other: break
  default: preconditionFailure("Array(decodingSequence:) and CBORValue(decoding:) disagree on \(bytes as NSData)")
  }
  if case .success(let items) = items {
    let written = items.reduce(into: Data()) { $0 += $1.encoded }
    guard (try? [CBORValue](decodingSequence: written)) == items else {
      preconditionFailure("The items of \(bytes as NSData), written one after another, did not read back")
    }
  }
}

/// Fed in two pieces, or a byte at a time, a sequence gives the items decoding it whole gives. Where that throws, the
/// stream gives the items of the bytes before those it still holds, and those it holds start with the item that
/// throws. It throws that item's error too, or waits where the item is cut short or holds a repeated key or invalid
/// text, which are found by the time the item ends.
func checkStream(_ bytes: Data, options: CBORDecodingOptions = CBORDecodingOptions()) {
  let whole = Result { () throws(CBORError) in try [CBORValue](decodingSequence: bytes, options: options) }
  let split = bytes.isEmpty ? 0 : Int(bytes[bytes.startIndex]) % (bytes.count + 1)
  for pieces in [[bytes[..<split], bytes[split...]], bytes.indices.map { bytes[$0...$0] }] {
    var decoder = CBORSequenceDecoder(options: options)
    var items: [CBORValue] = []
    var failure: CBORError?
    var fed = 0
    for piece in pieces where failure == nil {
      decoder.append(piece)
      fed += piece.count
      do throws(CBORError) {
        while let item = try decoder.next() { items.append(item) }
      } catch {
        failure = error
      }
    }
    switch whole {
    case .success(let expected):
      guard failure == nil, items == expected, decoder.bufferedByteCount == 0 else {
        preconditionFailure("Streaming \(bytes as NSData) disagrees with decoding it whole")
      }
    case .failure(let error):
      let held = bytes.startIndex + fed - decoder.bufferedByteCount
      let before = try? [CBORValue](decodingSequence: bytes[..<held], options: options)
      let failing = Result { () throws(CBORError) in try CBORValue(decoding: bytes[held...], options: options) }
      guard before == items, case .failure(let itemError) = failing, itemError == error else {
        preconditionFailure("Streaming \(bytes as NSData) stopped at \(held) after \(items.count) items, not at \(error)")
      }
      let mayWait = error == .truncated || error == .duplicateMapKey || error == .invalidUTF8
      guard failure == error || (failure == nil && mayWait && decoder.bufferedByteCount > 0) else {
        preconditionFailure("Streaming \(bytes as NSData) gave \(String(describing: failure)), not \(error)")
      }
    }
  }
}
