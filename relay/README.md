# Paper Plane local relay

Use Node 22.19.0 or newer, the minimum declared by the locked Miniflare and Undici versions. We tested Node 24.22.3 and 26.13.1. From this directory run `npm ci`, `npm run check`, `npm test` and `npm start`. Stop with Ctrl-C. Local state lives in the ignored `.wrangler/local` directory.

Post a single [Wire v1](../docs/SECURITY.md) binary challenge request, signed request or revocation to `http://127.0.0.1:8787/` with `Content-Type: application/octet-stream`. Read a binary challenge or result. Malformed requests get an empty HTTP 400. On overload (result 2), back off for at least one minute and obtain a new challenge. The emulator treats all clients as one loopback source and ignores forwarded IP headers. It disables request logging and telemetry. The [hosting guide](HOSTING.md) covers the separate HTTPS deployment, retention and idle budget.

Fetch offers the oldest waiting frame and moves it to the back until acknowledgement or expiry. This lets later notes through if a frame cannot be authenticated or an acknowledgement fails. Retries can arrive out of order. Deletion removes live data logically. Encrypted note bytes can remain in local database files, journals and snapshots.

One [SQLite Durable Object](https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/) serializes every route, so the challenge, winning claim, queue changes and global limits share one synchronous transaction. The Worker waits for storage sync before replying. An [alarm](https://developers.cloudflare.com/durable-objects/api/alarms/) targets the next deadline or one minute, whichever comes first. An existing earlier alarm stays scheduled. The first operation after restart and every subsequent operation purge due rows before use.

On migration, the relay totals existing records once. SQLite triggers maintain that total in the same transaction as each change. The relay tracks up to 1,024 live challenges separately in memory and rebuilds their counts from SQLite after a restart or rollback.

Logical accounting reserves 64 KiB for schema and metadata, 1536 bytes per route including all pairing slots, 256 per challenge, 128 per rate entry, 512 per note record and 1200 more for its ciphertext. The final MiB of 64 MiB is reserved for cleanup. Index and record allowances are conservative logical charges. Filesystem size, journals and snapshots can differ.

At invite expiry the relay drops pairing frames and approvals. It retains IDs and public pins to prevent reuse and authenticate revocation retries. Status then returns expired, even for an active route. Delivery continues on active routes. Active routes stay. Burned, expired unfinished and revoked routes are deleted seven days after the first such transition. Retries never extend that deadline. For older local tombstones with no recorded transition time, the seven days begin on migration. An expired invite still fails registration after cleanup.

The relay cannot open sealed claims. After a bad claim, A can send the signed revocation saved before erasing its identity. Either role can revoke a reservation before confirmation. The Macs verify ciphertext, compare fingerprints, restrict landings to three per friend per rolling minute and manage retry timing. The relay limits accepted sends across both directions and queues independently per direction.

Tests read the shared Swift fixtures, exercise deterministic deadlines and failure rollback in Node SQLite, and send concurrent requests to a real local Worker with persistent SQLite across restarts. Generated test ciphertext is opaque synthetic data.
