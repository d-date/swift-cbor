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
- `CBORMap.updateValue(_:forKey:)` replaces a value in place, keeping the entry's position and its key as the map holds it, or appends a new entry; `removeValue(forKey:)` leaves the other entries in order.
- Integers are major type 0 or 1 whatever Swift type they come from, so `map[1]` finds a decoded `1`.
- Decoding accepts every well-formed item: indefinite lengths, half precision, any tag, any simple value. It rejects what is not well-formed (RFC 8949 Appendix F), invalid UTF-8 and duplicate map keys. It knows no tag, so it does not check what one holds (§5.3.2): `c2 01` decodes to `2(1)` and `c1 61 61` to `1("a")`.
- `CBORValue` equality is the data model's (§5.6.1), so a map cannot hold two keys the RFC calls duplicates: `1.0` in half, single and double precision is one key, `-0.0` is `0.0`, and two maps with the same pairs in another order are equal. Integers and floats stay apart. Compare `encoded` to tell equal values apart on the wire.
- Bignums (tags 2 and 3) stay tags, as in the basic generic data model (§3.4.3): `2(h'05')` is not `5`, a map can hold both as keys, and `deterministicEncoding()` writes `c2 41 05`, `c2 42 00 05` and `c2 40` as they are. A protocol that uses bignums says how it writes them (§4.2.2). Preferred serialization writes those that major types 0 and 1 can hold as integers and drops leading zero bytes (§3.4.3); a protocol that makes a bignum equal to the integer of its value checks decoded maps for the keys that become equal.
- `CBORDecodingOptions` sets `maxDepth` and `allowsIndefiniteLength`; a protocol that forbids indefinite lengths passes `false`.
- `deterministicEncoding()` writes Core Deterministic Encoding (§4.2.1). `encoded` writes definite lengths in the order the map holds. `preferredEncoding` writes preferred serialization (§4.1) with tags as tags: floats as `deterministicEncoding()` writes them, maps in the order they hold.
- To check that input is deterministically encoded, encode it again: `try CBORValue(decoding: bytes).deterministicEncoding() == bytes`. That is `false` for a longer argument or float than needed, an indefinite length or unsorted keys, and throws what decoding throws. It is still `true` for a NaN with a payload, such as `f9 7e 01`, which §4.1 keeps, and for the bignums and tags above, such as `c2 41 05` and `c2 01`. `try CBORValue(decoding: bytes).preferredEncoding == bytes` checks preferred serialization the same way, in any key order.
- `description` prints a value in diagnostic notation (§8), such as `{1: h'01ff', "a": [2.5, null]}`, escaped to ASCII so that it is safe in a log or a terminal.
- Decoding takes `Data`, `[UInt8]` or any `ContiguousBytes` and reads the bytes where they are.
- Decoding throws `CBORError`; trailing bytes after the item are an error.
- Several items back to back are a CBOR Sequence ([RFC 8742](https://www.rfc-editor.org/rfc/rfc8742)): `[CBORValue](decodingSequence:)` reads one in memory, and `CBORSequenceDecoder` reads one as it arrives.

## CBOR Sequences

A CBOR Sequence is zero or more items written back to back, such as an `application/cbor-seq` body. One that is all in memory decodes to an array of its items:

```swift
let items = try [CBORValue](decodingSequence: payload)
```

`CBORSequenceDecoder` reads one as it arrives. Check `bufferedByteCount` plus each chunk against a bound before appending the chunk, and check that no bytes are left when the input ends. The bound caps the bytes not yet returned as items, and so the largest item. Returned bytes stay until `next()` has returned every byte or a later append moves the rest, so the buffer holds at most twice the bound. It grows by doubling and keeps its capacity, so its storage can reach about four times the bound:

```swift
var decoder = CBORSequenceDecoder()
for try await chunk in chunks {
  guard decoder.bufferedByteCount + chunk.count <= 1 << 20 else { throw TooLarge() }
  decoder.append(chunk)
  while let item = try decoder.next() { handle(item) }
}
guard decoder.bufferedByteCount == 0 else { throw CBORError.truncated }
```

To write a sequence, append each item's `encoded`. RFC 8742 §4.2 suggests showing a sequence as an array:

```swift
let items: [CBORValue] = [1, [2, 3], "a"]
let bytes = items.reduce(into: Data()) { $0 += $1.encoded }  // 01 82 02 03 61 61
CBORValue.array(items).description                           // [1, [2, 3], "a"]
```

- A sequence cannot tell an item missing whole from its end, so a protocol checks the count or the fields it needs.
- `nil` from `next()` means "not yet", not "the end". A sequence has no end marker, so the transport says when it ends, and `bufferedByteCount == 0` then shows that no item was cut short.
- The one-item entry points still reject trailing bytes. Where exactly one item is expected, decode it with `CBORValue(decoding:)`, not with one call to `next()`.

## Installation

Add the package to the dependencies in `Package.swift`, and the `CBOR` product to each target that uses it:

```swift
dependencies: [
  .package(url: "https://github.com/d-date/swift-cbor.git", from: "1.0.0")
],
targets: [
  .target(name: "MyTarget", dependencies: [.product(name: "CBOR", package: "swift-cbor")])
]
```

## Performance

`Benchmarks/` is a separate package, so its dependencies stay out of this one, whose only dependency, swift-serialization, is fetched only with the `Serialization` trait. It runs the same workloads through swift-cbor, [SwiftCBOR](https://github.com/valpackett/SwiftCBOR) 0.7.1 and [PotentCBOR](https://github.com/outfoxx/PotentCodables) 3.5.3, each through its own value tree: bytes to a tree, and a tree to bytes.

```sh
Benchmarks/run.sh              # every library, three sweeps, median of the sweeps
Benchmarks/run.sh swift-cbor   # only the benchmarks whose name matches
```

Every benchmark runs in its own process and reports the p50 wall clock of an iteration, the allocations of an iteration, and peak resident memory. The run stops if a benchmark fails or does no work. The workloads are generated from a fixed seed:

1. An mdoc DeviceResponse: 20 tag 24 items with a 10 KiB portrait, an MSO and a COSE_Sign1 with two certificates. Decoding also decodes every tag 24 payload, as a reader does.
2. 1,000 records `{"id", "name", "score", "tags", "active"}`.
3. 10,000 integers of mixed width (a) and 10,000 doubles (b).
4. One 1 MiB byte string (a) and 1,000 byte strings of 1 KiB (b).
5. 1,000 COSE-header-shaped maps with 3 to 6 integer keys, decoded one by one.

Apple M3 Max, macOS 27.3, Swift 6.4.4, release build. p50 per iteration and allocations per iteration:

| Workload | | swift-cbor | SwiftCBOR | PotentCBOR |
| --- | --- | --- | --- | --- |
| 1 mdoc | decode | 21.2 µs / 241 | 62.2 µs / 670 | 67.3 µs / 837 |
| 1 mdoc | encode | 1.2 µs / 2 | 4.1 µs / 51 | 4.2 µs / 10 |
| 2 records | decode | 409.6 µs / 1784 | 1675.3 µs / 16772 | 1835.0 µs / 20369 |
| 2 records | encode | 158.8 µs / 2 | 699.9 µs / 8078 | 647.7 µs / 18 |
| 3a integers | decode | 47.6 µs / 1 | 759.3 µs / 10007 | 1382.4 µs / 10015 |
| 3a integers | encode | 95.0 µs / 2 | 153.5 µs / 22 | 474.4 µs / 18 |
| 3b doubles | decode | 56.8 µs / 1 | 762.9 µs / 10007 | 1434.6 µs / 10015 |
| 3b doubles | encode | 67.1 µs / 2 | 173.7 µs / 23 | 457.5 µs / 19 |
| 4a 1 MiB bytes | decode | 13.8 µs / 2 | 14.0 µs / 4 | 14.1 µs / 4 |
| 4a 1 MiB bytes | encode | 13.8 µs / 2 | 14.0 µs / 2 | 14.0 µs / 4 |
| 4b 1,000 x 1 KiB | decode | 97.2 µs / 2001 | 163.6 µs / 2004 | 259.8 µs / 3012 |
| 4b 1,000 x 1 KiB | encode | 38.9 µs / 2 | 57.4 µs / 22 | 84.7 µs / 21 |
| 5 COSE maps | decode | 278.8 µs / 2663 | 1330.2 µs / 17659 | 1225.7 µs / 19029 |
| 5 COSE maps | encode | 207.1 µs / 2000 | 344.3 µs / 3134 | 584.7 µs / 5057 |
| geometric mean | | 52.4 µs | 153.1 µs | 214.8 µs |
| allocations, total | | 8,705 | 68,455 | 68,428 |

- The 1 MiB rows are bound by copying the bytes, so the three libraries tie.
- SwiftCBOR is run with `rejectDuplicateMapKeys`, as this package always rejects them. Its maps have no order, so its plain encoding turns key sorting off. PotentCBOR runs with its defaults.
- Runs on a busy laptop differ by a few percent; the three sweeps' ranges are in the `samples.tsv` that `run.sh` prints the path of.
- Peak resident memory is the process peak, which includes generating the workload, so it differs little between libraries. `run.sh` prints it, and the bytes allocated per iteration.

## Platforms

Swift 6.4. iOS 16, macOS 13, tvOS 16, watchOS 9 and visionOS 1; Linux, Windows, Android and WASI.

## swift-serialization

The `SerializationCBOR` module makes CBOR a [swift-serialization](https://github.com/swiftlang/swift-serialization) format. It is behind the `Serialization` trait and is off by default, so swift-serialization is not fetched unless you enable it:

```swift
.package(url: "https://github.com/d-date/swift-cbor.git", from: "1.0.0", traits: ["Serialization"])
```

A minor release can change `SerializationCBOR`, as [Source stability](#source-stability) says. To take only patch releases, depend on `.upToNextMinor(from: "1.0.0")` instead.

swift-serialization requires iOS and macOS 27, above this package's floor, so the trait only links it on Linux, Windows, Android and WASI. On Apple platforms the module builds empty.

```swift
import Serialization
import SerializationCBOR

@CommonSerializable @CommonDeserializable
struct Point { let x: Int; let y: Int }

let data = try CBORSerializer().serializeToData(Point(x: 1, y: -2))
let point = try CBORDeserializer().deserialize(Point.self, from: data)
```

Structs are maps with text keys, bytes (`serializeBytes`, `deserializeBytes`) are byte strings, integers use the shortest head and floats keep their width. An enum case is a one-entry map from the case name to a map of its associated values, and `nil` is `null`. Reading walks the input where it lies, without building a `CBORValue` tree or copying a `RawSpan`, and applies the checks of `CBORValue(decoding:)`: well-formedness, UTF-8, duplicate keys, the nesting limit, indefinite lengths only when the options allow them, and no trailing bytes. A struct field the type does not read is checked when its map finishes, without building its value. Tags and simple values only pass through `CBORSerializer.serialize(_: CBORValue)` and `CBORDeserializer.deserialize(CBORValue.self, from:)`, except bignums: `Int128` and `UInt128` are written as tag 2 or 3 beyond 64 bits, without leading zero bytes, and read from an integer or a bignum, leading zero bytes included.

swift-serialization does not conform `Data` yet. Its Foundation conformances are to live in swift-foundation, so this module does not add them either. Until then, a client that reads or writes `Data` conforms it itself, as this package's tests do.

### Performance

p50 per call and allocations per call, on an Apple M3 Max, macOS 27.3, Swift 6.4.4, release build, median of three sweeps. The module links only off Apple platforms, so this was measured on macOS 27 through a local package that compiles the same sources with the `Serialization` trait's define; the harness is not part of this repository. Every library decodes to the same values, and every run counts errors (none occurred). SwiftCBOR and PotentCBOR read and write `Codable` twins of the same types, as does Foundation's `JSONEncoder`.

| Workload | | SerializationCBOR | SerializationJSON | SwiftCBOR | PotentCBOR | Foundation JSON |
| --- | --- | --- | --- | --- | --- | --- |
| mdoc-like struct tree | read | 14.9 µs / 88 | 103.4 µs / 128 | 1562.6 µs / 6673 | 176.1 µs / 1321 | 86.6 µs / 462 |
| mdoc-like struct tree | write | 8.0 µs / 50 | 120.4 µs / 49 | 135.9 µs / 1631 | 154.1 µs / 888 | 56.0 µs / 234 |
| 1,000 records | read | 597.5 µs / 2993 | 682.5 µs / 4001 | 36143.1 µs / 225765 | 8335.4 µs / 57523 | 1675.3 µs / 7408 |
| 1,000 records | write | 238.5 µs / 1031 | 475.4 µs / 1027 | 5939.2 µs / 69028 | 6623.2 µs / 37547 | 1935.4 µs / 8015 |
| 100-entry dictionary | read | 20.3 µs / 8 | 9.5 µs / 8 | 710.7 µs / 4078 | 142.5 µs / 772 | 57.2 µs / 338 |
| 100-entry dictionary | write | 4.6 µs / 21 | 4.8 µs / 15 | 87.1 µs / 855 | 159.2 µs / 580 | 46.5 µs / 222 |
| geometric mean | | 34.1 µs | 75.4 µs | 1188.8 µs | 569.2 µs | 186.3 µs |
| allocations, total | | 4,191 | 5,228 | 308,030 | 98,631 | 16,679 |

- SerializationJSON reads the 100-entry dictionary faster. The gap is probably the per-key UTF-8 and duplicate-key checks that this reader makes and that JSON parsing here does not; it is not measured separately.
- The mdoc and record rows are bound by what the types themselves allocate: a `String` or `Data` that outgrows its inline storage takes a heap allocation per field.

## Source stability

swift-cbor follows [Semantic Versioning](https://semver.org). Code that uses the public API of the `CBOR` module keeps compiling until 2.0.

The promise does not cover these parts:

- The `SerializationCBOR` module and the `Serialization` trait. They follow swift-serialization, which is 0.x, so a minor release can change them until swift-serialization reaches 1.0.
- The test, fuzz and benchmark targets.
- Symbols whose names start with an underscore, and `@_spi` symbols.
- The text of error descriptions, of the message that `CBORError.malformed` carries, and of the diagnostic notation that `description` prints. That text stays valid §8 notation of the value.
- The exact bytes that `encoded` writes, beyond what its documentation promises. `deterministicEncoding()` writes the bytes that RFC 8949 §4.2.1 fixes for the value as `CBORValue` holds it, with tags 2 and 3 as tags. `preferredEncoding` writes the bytes that RFC 8949 §4.1 fixes for the value as `CBORValue` holds it, with tags as tags and `.raw` items as they are.

A minor release can add cases to `CBORError`, so a `switch` over it needs an `@unknown default`. The cases of `CBORValue` stay the same for 1.x, and bignums stay tags, so a map that holds `5` and `2(h'05')` decodes in every 1.x release.

A patch release never raises the Swift tools version or a minimum platform version. A minor release can, and its release notes say so.

## License

MIT. See [LICENSE](LICENSE).
