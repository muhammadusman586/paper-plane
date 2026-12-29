import { createServer } from "node:http";
import { start } from "./local.mjs";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
const root = await mkdtemp(join(tmpdir(), "plane-ui-"));
let relay;
const malformed = createServer((req, res) => {
  req.resume();
  res.end("<html>Unavailable</html>");
});
try {
  relay = await start(0, root);
  malformed.listen(0, "127.0.0.1");
  await once(malformed, "listening");
  const tests = spawn("swift", ["test"], {
    cwd: "..",
    stdio: "inherit",
    env: {
      ...process.env,
      PAPER_TEST_RELAY: relay.url.origin,
      PAPER_TEST_BAD_RELAY: "http://127.0.0.1:" + malformed.address().port,
    },
  });
  const [code] = await once(tests, "close");
  process.exitCode = code ?? 1;
} finally {
  malformed.close();
  malformed.closeAllConnections();
  await relay?.close();
  await rm(root, { recursive: true, force: true });
}
