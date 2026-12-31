# swift-cbor

CBOR ([RFC 8949](https://www.rfc-editor.org/rfc/rfc8949)) for Swift, with a typed value instead of `Any`.

```swift
import CBOR

let value: CBORValue = [1: 2, -1: 1, "name": "value"]
let bytes = value.encoded
let decoded = try CBORValue(decoding: bytes)
decoded.mapValue?[1]?.intValue  // 2
```

- Maps keep their entries in the order they were decoded or built, and are encoded in that order.
- Integers are major type 0 or 1 whatever Swift type they come from, so `map[1]` finds a decoded `1`.
- Decoding accepts every well-formed item: indefinite lengths, half precision, any tag, any simple value. It rejects what is not well-formed (RFC 8949 Appendix F), invalid UTF-8 and duplicate map keys.
- `CBORValue` equality is the data model's (§5.6.1), so a map cannot hold two keys the RFC calls duplicates: `1.0` in half, single and double precision is one key, `-0.0` is `0.0`, and two maps with the same pairs in another order are equal. Integers and floats stay apart. Compare `encoded` to tell equal values apart on the wire.
- `CBORDecodingOptions` sets `maxDepth` and `allowsIndefiniteLength`; a protocol that forbids indefinite lengths passes `false`.
- `deterministicEncoding()` writes Core Deterministic Encoding (§4.2.1). `encoded` writes definite lengths in the order the map holds.
- Decoding throws `CBORError`; trailing bytes after the item are an error.

## Platforms

Swift 6.4. iOS 16, macOS 13, tvOS 16, watchOS 9 and visionOS 1; Linux, Windows, Android and WASI.

## swift-serialization

The `SerializationCBOR` module makes CBOR a [swift-serialization](https://github.com/swiftlang/swift-serialization) format. It is behind the `Serialization` trait and is off by default, so swift-serialization is not fetched unless you enable it:

```swift
.package(url: "https://github.com/d-date/swift-cbor.git", .upToNextMinor(from: "0.1.0"), traits: ["Serialization"])
```

swift-serialization requires iOS and macOS 27, above this package's floor, so the trait only links it on Linux, Windows, Android and WASI. On Apple platforms the module builds empty.

## License

MIT. See [LICENSE](LICENSE).
