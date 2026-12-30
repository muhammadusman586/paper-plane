import { createServer } from "node:http";
import { start } from "./local.mjs";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
const root = await mkdtemp(join(tmpdir(), "plane-ui-"));
let relay, edge;
const silent = createServer((req) => req.resume());
const malformed = createServer((req, res) => {
  req.resume();
  res.end("<html>Unavailable</html>");
});
try {
  relay = await start(0, root);
  edge = await start(0, join(root, "edge"), "test/edge.ts");
  silent.listen(0, "127.0.0.1");
  await once(silent, "listening");
  malformed.listen(0, "127.0.0.1");
  await once(malformed, "listening");
  const tests = spawn("swift", ["test", ...process.argv.slice(2)], {
    cwd: "..",
    stdio: "inherit",
    env: {
      ...process.env,
      PAPER_TEST_RELAY: relay.url.origin,
      PAPER_TEST_EDGE: edge.url.origin,
      PAPER_TEST_SILENT: "http://127.0.0.1:" + silent.address().port,
      PAPER_TEST_BAD_RELAY: "http://127.0.0.1:" + malformed.address().port,
    },
  });
  const [code] = await once(tests, "close");
  process.exitCode = code ?? 1;
} finally {
  silent.close();
  silent.closeAllConnections();
  malformed.close();
  malformed.closeAllConnections();
  await relay?.close();
  await edge?.close();
  await rm(root, { recursive: true, force: true });
}
