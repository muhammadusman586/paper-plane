# Using PaperCrypto

The Swift library implements the client steps in [Wire v1](SECURITY.md). It does not connect to a relay. Run `swift test --filter PaperCryptoTests` from the repository root.

- Give PaperClient an exclusive, serialized owner per local store, a UTC clock in whole seconds and an Inbox. KeychainKeys keeps one protected record per friendship. Use a signed app with its own Keychain access group. MemoryKeys and MemoryInbox are disposable test doubles only.
- Exchange the invite privately. Pass only its registration fields to the relay using a signed register request. Call claim, confirm and accept in order. After a restart use resume to recover the exact outbound pairing frame by friendship ID. Never log frames or store their descriptions.
- Compare both full fingerprints outside the relay before calling approve. Pass the active status result to activate on both devices. Parsing a Frame checks structure only. Activation separately verifies the saved transcript and both signatures.
- Persist sealed bytes before sending. The caller owns retry and expiry cleanup. The Inbox must atomically insert ciphertext and reject an existing friendship, direction and message ID. Its contains check must match the original frame or its digest. A duplicate may be acknowledged again without another insertion. Never acknowledge a failed write.
- Retain the challenge request and response together. verifyRequest checks the signed bytes against that tuple and the supplied keys. The future relay must also enforce its own pins, consume the challenge exactly once in the operation transaction and serialize competing claims.
- Block delivery before calling revoke. Reuse the saved signed revocation for retries. The caller still needs the journal, backup exclusions, retention deadlines and recovery checks in the security design. Expired pending state is burned on access. A disconnected Mac needs a cleanup pass on startup.

The [shared fixtures](../Fixtures/v1/README.md) use synthetic data. Automated tests never instantiate KeychainKeys.
