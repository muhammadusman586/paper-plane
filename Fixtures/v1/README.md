# Wire v1 fixtures

Use manifest.json with the adjacent binary files. All data is synthetic. The clock is fixed at Unix second 1700000000. The test invite is public and expired. The manifest gives the expected frame type for accepted inputs. Omitted type means reject before authentication.

Lengths count bytes. SHA-256 digests use lowercase hex. For signed frames, verify the first signedLength bytes against the trailing 64 bytes. The Ed25519 public keys for A and B occupy zero-based, half-open ranges [85,117) and [149,181) of claim.bin. Each request has matching ask and challenge files with the same operation suffix. The cancel sample is an alternative to proceeding with pairing.

The Swift tests separately open the first Auth and AuthPSK ciphertexts from [RFC 9180 Appendix A.2](https://www.rfc-editor.org/rfc/rfc9180.html#appendix-A.2) using public test keys. CryptoKit generates its own ephemeral sender key, so the sender is checked by round trips.
