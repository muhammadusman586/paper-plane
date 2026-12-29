import { start } from "./local.mjs";
import { spawn } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createServer } from "node:http";
import { once } from "node:events";
import assert from "node:assert/strict";

const root = await mkdtemp(join(tmpdir(), "paper-e2e-"));
const db = join(root, "relay");
let relay, child, fault;
const proxy = createServer(async (req, res) => {
  try {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const body = Buffer.concat(chunks);
    if (fault === "beforeAck" && body[4] === 7 && body[22] === 8) {
      fault = null;
      child.kill("SIGKILL");
      return res.destroy();
    }
    const upstream = await fetch(relay.url, {
      method: "POST",
      body,
      headers: { "Content-Type": "application/octet-stream" },
    });
    const reply = Buffer.from(await upstream.arrayBuffer());
    if (
      fault === "afterSave" &&
      body[4] === 9 &&
      body[22] === 6 &&
      reply[6] === 0
    ) {
      fault = null;
      child.kill("SIGKILL");
      return res.destroy();
    }
    res.writeHead(upstream.status).end(reply);
  } catch {
    res.destroy();
  }
});
try {
  relay = await start(0, db);
  proxy.listen(0, "127.0.0.1");
  await once(proxy, "listening");
  const address = "http://127.0.0.1:" + proxy.address().port;
  async function run(name, ...commands) {
    const interrupted = !!fault;
    child = spawn(
      "../.build/debug/ProcessClient",
      [root, name, address, ...commands],
      { stdio: "ignore", timeout: 15000 },
    );
    const [code, signal] = await once(child, "exit");
    assert.equal(signal, interrupted ? "SIGKILL" : null);
    assert.equal(
      code,
      interrupted ? null : commands.includes("crash") ? 77 : 0,
      name + " " + commands.join(" "),
    );
    assert.ok(!fault);
  }
  const a = (...cmd) => run("a", ...cmd),
    b = (...cmd) => run("b", ...cmd);
  await a("invite", "sync");
  await b("claim", "sync");
  await a("sync", "compare");
  await b("sync", "approve", "sync");
  await a("approve", "sync", "active");
  await b("sync", "active");
  console.log("PASS pairing across process restarts");
  await a("send1", "crash");
  await a("waiting", "sync", "sent");
  await relay.close();
  relay = await start(0, db);
  await b("sync", "land");
  await b("read1", "sync", "empty");
  console.log(
    "PASS offline recipient, save-before-send crash, relay and reader restart",
  );
  await b("send2", "sync", "sent");
  fault = "beforeAck";
  await a("sync");
  await a("land", "read2", "empty");
  await a("sync", "sync", "empty");
  console.log(
    "PASS inbox crash, open before acknowledgement, reverse direction",
  );
  fault = "afterSave";
  await a("send3", "sync");
  await b("sync", "land", "read3", "empty");
  await a("waiting", "sync", "sent");
  await b("sync", "empty");
  console.log("PASS lost acceptance and retry after relay deletion");
  await a("revoke", "sync", "removed");
  await b("sync", "blocked", "revoke", "sync", "removed");
  console.log("PASS revocation");
} finally {
  proxy.close();
  proxy.closeAllConnections();
  await relay?.close();
  await rm(root, { recursive: true, force: true });
}
