import { createServer } from "node:http";
import { start } from "./local.mjs";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
const root = await mkdtemp(join(tmpdir(), "plane-ui-"));
let relay, edge, backend;
let delayed = false;
let cancelled = false;
let syncs = 0;
let redirect = false;
const sockets = new Set();

const slow = createServer(async (req, res) => {
  try {
    if (req.url === "/reset") {
      syncs = 0;
      sockets.clear();
      return res.end();
    }
    if (req.url === "/sockets") return res.end(String(sockets.size));
    if (req.url === "/redirect") {
      redirect = true;
      return res.end();
    }
    if (redirect) {
      redirect = false;
      return res.writeHead(307, { Location: "/" }).end();
    }
    if (req.url === "/delay") {
      delayed = true;
      syncs = 0;
      return res.end();
    }
    if (req.url === "/count") return res.end(String(syncs));
    if (req.url === "/cancelled") return res.end(String(cancelled));
    sockets.add(req.socket);
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const body = Buffer.concat(chunks);
    if (body[4] === 7 && body[22] === 7) syncs++;
    if (delayed) await new Promise((resolve) => setTimeout(resolve, 1000));
    const reply = await fetch(backend.url, {
      method: "POST",
      body,
      headers: { "Content-Type": "application/octet-stream" },
    });
    const data = Buffer.from(await reply.arrayBuffer());
    if (body[4] === 9 && body[22] === 9 && data[6] === 0) cancelled = true;
    res.writeHead(reply.status).end(data);
  } catch {
    res.destroy();
  }
});
const silent = createServer((req) => req.resume());
const malformed = createServer((req, res) => {
  req.resume();
  res.end("<html>Unavailable</html>");
});
try {
  relay = await start(0, root);
  edge = await start(0, join(root, "edge"), "test/edge.ts");
  backend = await start(0, join(root, "backend"));
  slow.listen(0, "127.0.0.1");
  await once(slow, "listening");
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
      PAPER_TEST_SLOW: "http://127.0.0.1:" + slow.address().port,
      PAPER_TEST_EDGE: edge.url.origin,
      PAPER_TEST_SILENT: "http://127.0.0.1:" + silent.address().port,
      PAPER_TEST_BAD_RELAY: "http://127.0.0.1:" + malformed.address().port,
    },
  });
  const [code] = await once(tests, "close");
  process.exitCode = code ?? 1;
} finally {
  slow.close();
  slow.closeAllConnections();
  await backend?.close();
  silent.close();
  silent.closeAllConnections();
  malformed.close();
  malformed.closeAllConnections();
  await relay?.close();
  await edge?.close();
  await rm(root, { recursive: true, force: true });
}
