# Using PaperCrypto

The Swift library implements the client steps in [Wire v1](SECURITY.md). It does not connect to a relay. Run `swift test --filter PaperCryptoTests` from the repository root.

- Give PaperClient an exclusive, serialized owner per local store, a UTC clock in whole seconds and an Inbox. KeychainKeys keeps one protected record per friendship. Use a signed app with its own Keychain access group. MemoryKeys and MemoryInbox are disposable test doubles only.
- Exchange the invite privately. Pass only its registration fields to the relay using a signed register request. Call claim, confirm and accept in order. After a restart use resume to recover the exact outbound pairing frame by friendship ID. Never log frames or store their descriptions.
- Compare both full fingerprints outside the relay before calling approve. Pass the active status result to activate on both devices. Parsing a Frame checks structure only. Activation separately verifies the saved transcript and both signatures.
- Persist sealed bytes before sending. The caller owns retry and expiry cleanup. The Inbox must atomically insert ciphertext and reject an existing friendship, direction and message ID. Its expiry lookup must match the friendship, direction, message ID and original frame digest. Keep that record after deleting opened ciphertext. Retry with a fresh acknowledgement challenge and `sign(_:challenge:direction:messageID:digest:)` until success or note expiry. No acknowledgement is needed at or after expiry. A duplicate may be acknowledged again without another insertion. Never acknowledge a failed write.
- Retain the challenge request and response together. verifyRequest checks the signed bytes against that tuple and the supplied keys. The future relay must also enforce its own pins, consume the challenge exactly once in the operation transaction and serialize competing claims.
- Block delivery before calling revoke. Reuse the saved signed revocation for retries. The caller still needs the journal, backup exclusions, retention deadlines and recovery checks in the security design. Cancellation or a failed pairing saves a signed revocation before erasing the identity whenever the peer keys are known. Resume it with `resume(_:kind: .revocation)` and retry it like an active revocation. Without a claim the invite expires in ten minutes. Expired pending state is burned on access. A disconnected Mac needs a cleanup pass on startup.

The [shared fixtures](../Fixtures/v1/README.md) use synthetic data. Automated tests never instantiate KeychainKeys.

## Local delivery

Use one Delivery on a serial background queue, with one directory and one dedicated key store per copy. Call sync periodically, including while disconnected. It runs cleanup before network work and persists backoff. Call landed after animation, read on click and dismiss only after the reader closes. A rejected active request suspends the route until explicit removal because Wire v1 cannot distinguish revocation from a generic rejection. A disconnected recipient is invisible to the sender. Waiting indicates local retries and sent means relay acceptance.

The excluded directory holds an exclusive SQLite database with a prepared and committed snapshot. The protected marker contains the pair, generation and snapshot digest together so signing keys never enter SQLite. Recovery promotes only a matching preparation. Missing or inconsistent state fails closed. Initial setup requires an entitled signed app for Keychain access. The store supports one friendship at a time and rewrites its bounded snapshot on changes.

Run `swift test`, then `swift build --product ProcessClient && (cd relay && npm ci && node delivery.mjs)` with Node 26. The process harness uses only temporary synthetic keys, a private temporary invite exchange and a loopback fault proxy. It kills clients at acknowledgement and acceptance boundaries and restarts the actual local relay against the same database.
