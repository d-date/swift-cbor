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
- Decoding accepts every well-formed item: indefinite lengths, half precision, any tag, any simple value. It rejects what is not well-formed (RFC 8949 Appendix F), invalid UTF-8 and duplicate map keys.
- ``CBORValue`` equality is the data model's (§5.6.1), so a map cannot hold two keys the RFC calls duplicates. Compare ``CBORValue/encoded`` to tell equal values apart on the wire.
- ``CBORDecodingOptions`` sets the nesting limit and whether indefinite lengths are read.
- ``CBORValue/deterministicEncoding()`` writes Core Deterministic Encoding (§4.2.1).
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
