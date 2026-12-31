# Security policy

## Supported versions

Security fixes ship in patch releases of the latest 1.x minor release. 0.x releases are not supported.

## Reporting a vulnerability

Report a vulnerability privately through [a GitHub security advisory](https://github.com/d-date/swift-cbor/security/advisories/new). Do not open a public issue for it.

## Scope

swift-cbor decodes input that an attacker can choose. These are in scope:

- A crash, a hang, or unbounded memory or stack use while decoding untrusted input.
- Decoding that accepts what RFC 8949 forbids: an item that is not well-formed, invalid UTF-8 in a text string, or a duplicate map key.
- Encoding that writes malformed CBOR.
