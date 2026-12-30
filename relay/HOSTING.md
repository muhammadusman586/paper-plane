# Running the relay for two Macs

Hosting needs separate approval. Run these commands in `relay`. Use `npm ci`, `npm run check`, `npm test` and `node desktop.mjs` locally first. The last command simulates Cloudflare on loopback. Preview the hosted bundle with `npx wrangler@4.177.0 deploy --dry-run`.

## After approval

1. Check the intended Workers Free account and choose an unused, hard to guess Worker name. Pass it with `--name` on every command and keep it out of the repository. Keep Workers Logs, traces, live tail, Logpush and preview URLs off. Use a direct HTTPS workers.dev origin with no redirect, IP header transforms or other Workers in front.
2. Run `npx wrangler@4.177.0 deploy`. Requests fail closed until you set the secret. With shell tracing off, run `openssl rand -hex 32 | npx wrangler@4.177.0 secret put SOURCE_KEY` once. Keep the secret stable across builds. Rotation resets caller limits.
3. Build both apps with `PAPER_RELAY_URL` set to that HTTPS origin plus `:8443`. On one tested network, HTTP/3 replies on port 443 were often lost (8 of 20 arrived) while 8443 delivered 30 of 30. Compare fingerprints privately and approve on both Macs. Send a disposable note each way, quit and reopen one Mac, then check removal. Check only aggregate [Worker usage](https://developers.cloudflare.com/workers/platform/limits/) and [Durable Object metrics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/). Never record addresses, invites, keys, bodies or note text.
4. To pause access, disable the workers.dev route and verify the app goes offline. For permanent removal, confirm the target and data loss first, then run `npx wrangler@4.177.0 delete` and verify the Worker and its Durable Object namespace are gone. Disabling traffic alone leaves stored data.

## Privacy and retention

The Worker uses Cloudflare’s [CF-Connecting-IP](https://developers.cloudflare.com/fundamentals/reference/http-headers/#cf-connecting-ip) and forwards only an HMAC-SHA256 tag for the IPv4 address or IPv6 /64. Two friends on the same router share the four outstanding challenges and five invites per hour. The relay keeps challenge tags for up to 60 seconds and invite counters for an hour. The provider sees traffic metadata.

Acknowledgement or removal deletes live encrypted notes. Otherwise they expire within seven days. Duplicate records remain until envelope expiry plus 120 seconds. Live routes remain until removal. [SQLite point-in-time recovery](https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/) can restore earlier contents for 30 days, so ciphertext could be recoverable for about 37 days from upload. Expiry and alarms do not guarantee physical erasure.

## Idle budget

Run `node --test --test-name-pattern="two idle" test/relay.test.mjs`. With one active pair, a single idle poll measured 53 SQL row reads with no notes and 51 with a full week of history (1,400 acknowledged notes, 100 per Mac per day). Both took two requests, three writes including indexes and zero alarm resets. With that history, two overlapping polls measured four requests, 101 reads and six writes. The first challenge schedules one alarm. Later requests keep any earlier alarm.

At 14 seconds per poll, round up to 6,172 rounds per day. Allow 1,440 alarms, one scheduling write and 100 reads per alarm, plus one read per alarm lookup. [Cloudflare’s free quotas](https://developers.cloudflare.com/durable-objects/platform/pricing/) apply separately.

| Daily use for two idle Macs              | Estimate | Free limit |  Share |
| ---------------------------------------- | -------: | ---------: | -----: |
| Worker requests                          |   24,688 |    100,000 | 24.69% |
| Object requests including alarms         |   26,128 |    100,000 | 26.13% |
| SQLite writes including alarm scheduling |   38,472 |    100,000 | 38.47% |
| SQLite reads with allowances             |  792,060 |  5,000,000 | 15.84% |

Keep one relay to two pairs at most. Look at Cloudflare’s usage page after the first day.

A new workers.dev subdomain can take a while to get its certificate. Until then connections fail with a TLS error.

These estimates extrapolate local idle polls with a week of retained history. They exclude the cost of sending and acknowledging those notes. Migration, cold starts, cleanup, pairing, other users, retries and abuse consume extra quota. Check actual duration, CPU, storage and usage before expanding access. Sending wakes the next poll immediately. Typical arrival depends on network delays, animation and quiet time.
