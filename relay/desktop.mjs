import { start } from "./local.mjs";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
const root = await mkdtemp(join(tmpdir(), "plane-ui-"));
let relay;
try {
  relay = await start(0, root);
  const tests = spawn("swift", ["test"], {
    cwd: "..",
    stdio: "inherit",
    env: { ...process.env, PAPER_TEST_RELAY: relay.url.origin },
  });
  const [code] = await once(tests, "close");
  process.exitCode = code ?? 1;
} finally {
  await relay?.close();
  await rm(root, { recursive: true, force: true });
}
