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
let offline = false;
const proxy = createServer(async (req, res) => {
  try {
    if (offline) return res.destroy();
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
  async function pair(left = a, right = b) {
    await left("invite", "sync");
    await right("claim", "sync");
    await left("sync", "compare");
    await right("sync", "approve", "sync");
    await left("approve", "sync", "active");
    await right("sync", "active");
  }
  await pair();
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
  await b("quiet");
  await a("send4", "sync", "send5", "sync", "send6", "sync", "sent");
  await b("sync", "held", "sync", "held", "sync", "held");
  await b(
    "held",
    "minute",
    "resume",
    "land",
    "read4",
    "land",
    "read5",
    "land",
    "read6",
    "empty",
  );
  await b("sync", "empty");
  console.log("PASS quiet restart, three ordered arrivals, no duplicates");
  await a("quiet");
  await b("send7", "sync", "sent");
  await a("sync", "held");
  await a("week", "held", "resume", "empty");
  console.log("PASS held note expires after seven days");
  await a("revoke", "sync", "removed");
  await b("sync", "blocked", "revoke", "sync", "removed");
  console.log("PASS revocation");
  await pair();
  await a("quiet");
  await b("send8", "sync", "send9", "sync");
  await a("sync", "held");
  offline = true;
  await a("revoke", "sync", "removing", "refused");
  offline = false;
  await a("removing", "resume", "empty", "retry", "sync", "removed", "refused");
  await b("send10", "sync", "blocked", "refused");
  console.log(
    "PASS offline removal, restart, automatic retry and refused send",
  );
  const c = (...cmd) => run("c", ...cmd),
    d = (...cmd) => run("d", ...cmd),
    e = (...cmd) => run("e", ...cmd);
  await pair(c, d);
  await c("send11", "sync", "sent");
  await relay.close();
  relay = await start(0, join(root, "empty"));
  await c("revoke", "sync", "removing");
  await relay.close();
  relay = await start(0, db);
  await pair(c, e);
  await c("minute", "sync", "active");
  await d("sync", "blocked", "minute", "sync", "blocked", "refused");
  await c("send12", "sync", "sent");
  await e("sync", "land", "read12", "empty");
  console.log(
    "PASS restored relay removes old friend across restarts and new pairing",
  );
  await c("send13", "sync", "sent");
  await e("sync");
  await relay.close();
  relay = await start(0, join(root, "lost"));
  await e("sync", "blocked", "land", "read13", "refused");
  await relay.close();
  relay = await start(0, db);
  await e("minute", "sync", "active");
  console.log(
    "PASS saved note readable while suspended and restored relay resumes delivery",
  );
} finally {
  proxy.close();
  proxy.closeAllConnections();
  await relay?.close();
  await rm(root, { recursive: true, force: true });
}
