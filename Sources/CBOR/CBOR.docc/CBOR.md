# ``CBOR``

Encode and decode CBOR (RFC 8949) as a typed value instead of `Any`.

## Overview

``CBORValue`` holds one CBOR data item. Build one with literals, encode it with ``CBORValue/encoded``, and decode bytes with ``CBORValue/init(decoding:options:)``:

```swift
import CBOR

let value: CBORValue = [1: 2, -1: 1, "name": "value"]
let bytes = value.encoded
let decoded = try CBORValue(decoding: bytes)
decoded.mapValue?[1]?.intValue  // 2
```

- Maps keep their entries in the order they were decoded or built, and are encoded in that order.
- Integers are major type 0 or 1 whatever Swift type they come from, so `map[1]` finds a decoded `1`.
- Decoding accepts every well-formed item: indefinite lengths, half precision, any tag, any simple value. It rejects what is not well-formed (RFC 8949 Appendix F), invalid UTF-8 and duplicate map keys. It does not check what a tag holds (§5.3.2), so `c2 01` decodes to `2(1)`.
- ``CBORValue`` equality is the data model's (§5.6.1), so a map cannot hold two keys the RFC calls duplicates. Compare ``CBORValue/encoded`` to tell equal values apart on the wire.
- Bignums (tags 2 and 3) stay tags, as in the basic generic data model (§3.4.3): `2(h'05')` is not `5`, a map can hold both as keys, and ``CBORValue/deterministicEncoding()`` writes `c2 41 05` and `c2 42 00 05` as they are. A protocol that uses bignums says how it writes them (§4.2.2). Preferred serialization writes those that major types 0 and 1 can hold as integers and drops leading zero bytes (§3.4.3); a protocol that makes a bignum equal to the integer of its value checks decoded maps for the keys that become equal.
- ``CBORDecodingOptions`` sets the nesting limit and whether indefinite lengths are read.
- ``CBORValue/deterministicEncoding()`` writes Core Deterministic Encoding (§4.2.1). ``CBORValue/preferredEncoding`` writes preferred serialization (§4.1) with tags as tags: floats as ``CBORValue/deterministicEncoding()`` writes them, maps in the order they hold. To check that input is deterministically encoded, encode it again: `try CBORValue(decoding: bytes).deterministicEncoding() == bytes`. That is `false` for a longer argument or float than needed, an indefinite length or unsorted keys, and throws what decoding throws. It is still `true` for a NaN with a payload, such as `f9 7e 01`, which §4.1 keeps, and for the bignums and tags above, such as `c2 41 05` and `c2 01`. `try CBORValue(decoding: bytes).preferredEncoding == bytes` checks preferred serialization the same way, in any key order.
- Decoding throws ``CBORError``, and bytes left over after the item are an error.
- A CBOR Sequence (RFC 8742), items written back to back, decodes with ``Swift/Array/init(decodingSequence:options:)`` when it is all in memory and with ``CBORSequenceDecoder`` as it arrives. To write one, append each item's ``CBORValue/encoded``. RFC 8742 §4.2 suggests showing a sequence as an array, which `CBORValue.array(items).description` prints.

## Topics

### Values

- ``CBORValue``
- ``CBORMap``
- ``CBORSimpleValue``
- ``CBORRawItem``

### Editing maps

- ``CBORMap/updateValue(_:forKey:)``
- ``CBORMap/removeValue(forKey:)``

### Reading floats

- ``CBORValue/doubleValue``

### Decoding

- ``CBORDecodingOptions``
- ``CBORError``

### Sequences

- ``Swift/Array/init(decodingSequence:options:)``
- ``CBORSequenceDecoder``

### Diagnostic notation

- ``CBORValue/description``
- ``CBORMap/description``
- ``CBORSimpleValue/description``
- ``CBORRawItem/description``
