import test from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { ed25519 } from "@noble/curves/ed25519.js";
import { Store } from "../src/store.ts";
import { hash, join, parse, prefix, same } from "../src/wire.ts";
import { start } from "../local.mjs";

const u = Uint8Array.of.bind(Uint8Array);
const random = (n) => crypto.getRandomValues(new Uint8Array(n));
const seconds = (n) => {
  const d = new Uint8Array(8);
  new DataView(d.buffer).setBigUint64(0, BigInt(n));
  return d;
};
function identity() {
  const secret = random(32);
  return {
    key: join(random(32), ed25519.getPublicKey(secret)),
    sign: (d) => join(d, ed25519.sign(d, secret)),
  };
}
const now = Math.floor(Date.now() / 1000);
function pair(t = now, invite = random(16)) {
  const f = random(16),
    a = identity(),
    b = identity();
  const reg = join(invite, f, seconds(t), seconds(t + 600), a.key);
  const claim = join(prefix(2), reg, b.key, u(1), random(80));
  const confirm = join(prefix(3), reg, b.key, u(0), random(80));
  const transcript = hash(join(prefix(4), reg, b.key, claim, confirm));
  const ask = (op, role = 0) => join(prefix(7), f, u(role, op));
  const request = (token, op, role = 0, body = u(), signer = [a, b][role]) =>
    signer.sign(
      join(
        prefix(9),
        f,
        u(role, op),
        token,
        u(body.length >> 8, body.length),
        body,
      ),
    );
  const approve = (role, digest = transcript) =>
    [a, b][role].sign(join(prefix(5), f, u(role), digest));
  const revoke = (peer = b) =>
    a.sign(join(prefix(10), f, u(0), a.key, peer.key));
  const note = (role = 0, created = t, expiry = created + 604800) =>
    join(
      prefix(6),
      f,
      u(role),
      hash([a, b][role].key),
      hash([b, a][role].key),
      random(16),
      seconds(created),
      seconds(expiry),
      random(1074),
    );
  return { f, a, b, reg, claim, confirm, ask, request, approve, revoke, note };
}
function local(ctx, setup) {
  const db = new DatabaseSync(":memory:");
  ctx.after(() => db.close());
  const storage = {
    sql: {
      exec(q, ...args) {
        const stmt = db.prepare(q);
        const rows = stmt.all(...args);
        return {
          columnNames: stmt.columns().map((c) => c.name),
          one: () => rows[0],
          toArray: () => rows,
          next: () => ({ value: rows[0] }),
        };
      },
    },
    transactionSync(fn) {
      db.exec("BEGIN");
      try {
        const value = fn();
        db.exec("COMMIT");
        return value;
      } catch (e) {
        db.exec("ROLLBACK");
        throw e;
      }
    },
  };
  setup?.(db);
  const store = new Store(storage);
  const run = (d, t = now, source = "local") => store.handle(d, source, t);
  const send = (p, op, role = 0, body = u(), t = now, source = "local") => {
    const token = run(p.ask(op, role), t, source);
    if (token[4] === 11) return token;
    const answer = run(p.request(token, op, role, body), t, source);
    parse(answer, 11);
    return answer;
  };
  const p = pair();
  const call = (...args) => send(p, ...args);
  const ok = (...args) => assert.equal(call(...args)[6], 0);
  function activate() {
    ok(1, 0, p.reg);
    ok(2, 1, p.claim);
    ok(3, 0, p.confirm);
    ok(4, 0, p.approve(0));
    ok(4, 1, p.approve(1));
  }
  return { p, db, store, storage, run, send, call, ok, activate };
}
test("nonce tuple, forged signature, replay and expiry", (ctx) => {
  const { run, p, ok } = local(ctx);
  const c = run(p.ask(1));
  assert.equal(run(p.request(c, 5))[6], 1);
  assert.equal(run(p.request(c, 1, 0, p.reg, p.b))[6], 1);
  const d = p.request(c, 1, 0, p.reg);
  assert.equal(run(d)[6], 0);
  assert.equal(run(d)[6], 1);
  ok(1, 0, p.reg);
  const token = run(p.ask(5));
  assert.equal(run(p.request(token, 5, 0, u(), p.b))[6], 1);
  assert.equal(run(p.request(token, 5), now + 60)[6], 3);
});
test("pinned transcript, one approval, activation, retry and revocation", (ctx) => {
  const { run, call, p, ok, db } = local(ctx);
  ok(1, 0, p.reg);
  assert.equal(call(5)[9], 0);
  ok(2, 1, p.claim);
  ok(2, 1, p.claim);
  assert.equal(call(5, 1)[9], 1);
  const changed = p.confirm.slice();
  changed[117] ^= 1;
  assert.equal(call(3, 0, changed)[6], 1);
  ok(3, 0, p.confirm);
  ok(3, 0, p.confirm);
  const bad = p.approve(0);
  bad[60] ^= 1;
  assert.equal(call(4, 0, bad)[6], 1);
  assert.equal(call(4, 1, p.approve(1, random(32)))[6], 1);
  ok(4, 1, p.approve(1));
  assert.equal(call(5)[9], 2);
  assert.equal(call(6, 0, p.note())[6], 1);
  ok(4, 0, p.approve(0));
  ok(4, 0, p.approve(0));
  assert.equal(call(5)[9], 3);
  assert.equal(call(9)[6], 1);
  assert.equal(run(p.revoke(identity()))[6], 1);
  ok(6, 0, p.note());
  ok(6, 1, p.note(1));
  assert.equal(run(p.revoke())[6], 0);
  assert.equal(run(p.revoke())[6], 0);
  assert.equal(call(7)[6], 1);
  assert.equal(call(6, 0, p.note())[6], 1);
  assert.equal(db.prepare("SELECT count(*) n FROM notes").get().n, 0);
});
test("cancel before activation burns both identifiers", (ctx) => {
  const { p, ok, call, send } = local(ctx);
  ok(1, 0, p.reg);
  ok(2, 1, p.claim);
  ok(9, 1);
  ok(9);
  assert.equal(call(5)[9], 4);
  assert.equal(call(1, 0, p.reg)[6], 1);
  assert.equal(call(3, 0, p.confirm)[6], 1);
  const other = pair(now, p.reg.slice(0, 16));
  assert.equal(send(other, 1, 0, other.reg)[6], 1);
});
test("invite and note time boundaries, purge, hard cap and digest retention", (ctx) => {
  const { p, call, ok, activate, send, db, store } = local(ctx);
  const future = pair(now + 121);
  assert.equal(send(future, 1, 0, future.reg)[6], 3);
  const pending = pair();
  assert.equal(send(pending, 1, 0, pending.reg)[6], 0);
  assert.equal(send(pending, 2, 1, pending.claim)[6], 0);
  activate();
  assert.equal(call(6, 0, p.note(0, now + 121))[6], 3);
  assert.equal(call(6, 0, p.note(0, now - 10, now))[6], 3);
  ok(6, 0, p.note(0, now, now + 5));
  assert.equal(store.next(), now + 5);
  assert.equal(call(7, 1, u(), now + 5)[6], 4);
  const count = () => db.prepare("SELECT count(*) n FROM notes").get().n;
  assert.equal(count(), 1);
  store.sweep(now + 125);
  assert.equal(count(), 0);
  assert.equal(send(pending, 5, 0, u(), now + 600)[6], 3);
  assert.equal(
    db
      .prepare(
        "SELECT count(*) n FROM routes WHERE claim IS NOT NULL OR reg IS NOT NULL",
      )
      .get().n,
    0,
  );
  ok(6, 0, p.note(0, now + 720), now + 600);
  assert.equal(call(7, 1, u(), now + 600 + 604800)[6], 4);
});
test("oldest by direction, acknowledgement and changed digest", (ctx) => {
  const { p, activate, call, ok, db } = local(ctx);
  activate();
  const one = p.note(),
    two = p.note(),
    ack = join(u(0), one.slice(86, 102), hash(one));
  const wrong = one.slice();
  wrong[54] ^= 1;
  assert.equal(call(6, 0, wrong)[6], 1);
  ok(6, 0, one);
  ok(6, 0, two);
  assert.equal(call(7, 0)[6], 4);
  assert.ok(same(call(7, 1).slice(9), one));
  const bad = ack.slice();
  bad[20] ^= 1;
  assert.equal(call(8, 1, bad)[6], 1);
  ok(8, 1, ack);
  ok(8, 1, ack);
  ok(6, 0, one);
  assert.equal(db.prepare("SELECT count(frame) n FROM notes").get().n, 1);
  assert.ok(same(call(7, 1).slice(9), two));
  one[150] ^= 1;
  assert.equal(call(6, 0, one)[6], 1);
});
test("challenge slots survive restart and return to the original source", (ctx) => {
  const { p, run, storage, activate } = local(ctx);
  activate();
  const token = run(p.ask(7), now, "first");
  for (let i = 0; i < 3; i++) run(p.ask(7), now, "first");
  const reopened = new Store(storage);
  const ask = (t = now) => reopened.handle(p.ask(7), "first", t);
  assert.equal(ask()[6], 2);
  assert.equal(reopened.handle(p.request(token, 7, 0), "second", now)[6], 4);
  assert.equal(ask(now + 1)[4], 8);
  assert.equal(ask(now + 1)[6], 2);
  for (let i = 0; i < 3; i++) assert.equal(ask(now + 60)[4], 8);
  assert.equal(ask(now + 60)[6], 2);
});

const reserved = (db) =>
  db.prepare("SELECT reserved FROM usage WHERE id=1").get().reserved;
test("delivery releases ciphertext and retention charges separately", (ctx) => {
  const { p, db, store, activate, ok } = local(ctx);
  const base = reserved(db);
  activate();
  const paired = reserved(db);
  assert.equal(paired, base + 1536 + 128);
  const note = p.note();
  ok(6, 0, note);
  assert.equal(reserved(db), paired + 128 + 512 + 1200);
  ok(8, 1, join(u(0), note.slice(86, 102), hash(note)));
  assert.equal(reserved(db), paired + 128 + 512);
  store.sweep(now + week + 121);
  assert.equal(reserved(db), base + 1536);
});

test("four per source and 1024 global challenges", (ctx) => {
  const { run, p } = local(ctx);
  for (let i = 0; i < 1024; i++)
    assert.equal(run(p.ask(5), now, String(i >> 2))[4], 8);
  assert.equal(run(p.ask(5), now, "extra")[6], 2);
  assert.equal(run(p.ask(5), now + 60)[4], 8);
  for (let i = 0; i < 3; i++) assert.equal(run(p.ask(5), now + 60)[4], 8);
  assert.equal(run(p.ask(5), now + 60)[6], 2);
});
test("five invites per hour and 32 unfinished globally", (ctx) => {
  const { send } = local(ctx);
  const register = (source, t = now) => {
    const p = pair(t);
    return send(p, 1, 0, p.reg, t, source)[6];
  };
  for (let i = 0; i < 5; i++) assert.equal(register("a"), 0);
  assert.equal(register("a"), 2);
  for (let i = 0; i < 27; i++) assert.equal(register(String(i)), 0);
  assert.equal(register("extra"), 2);
  assert.equal(register("a", now + 3599), 2);
  assert.equal(register("a", now + 3600), 0);
});
test("30 sends per route per minute, 100 queued per direction", (ctx) => {
  const { p, ok, call, activate } = local(ctx);
  activate();
  for (let i = 0; i < 100; i++) {
    const t = now + 60 * Math.floor(i / 30);
    ok(6, 0, p.note(), t);
    if (i === 29) assert.equal(call(6, 1, p.note(1), t + 59)[6], 2);
  }
  assert.equal(call(6, 0, p.note(), now + 180)[6], 2);
  ok(6, 1, p.note(1), now + 180);
});
test("logical storage reserve refuses growth without evicting accepted notes", (ctx) => {
  const { p, activate, ok, db, run } = local(ctx);
  activate();
  ok(6, 0, p.note());
  db.exec(
    "WITH RECURSIVE rows(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM rows WHERE i<43000) INSERT INTO routes(f,state) SELECT randomblob(16),4 FROM rows",
  );
  assert.equal(run(p.ask(6))[6], 2);
  assert.equal(db.prepare("SELECT count(frame) n FROM notes").get().n, 1);
  assert.equal(run(p.revoke())[6], 0);
});
test("loopback Worker serializes competing claims and preserves delivery across restarts", async (ctx) => {
  const dir = mkdtempSync(tmpdir() + "/paper-plane-");
  let worker;
  ctx.after(async () => {
    await worker?.close();
    rmSync(dir, { recursive: true, force: true });
  });
  async function restart() {
    await worker?.close();
    worker = await start(0, dir);
    assert.equal(worker.url.hostname, "127.0.0.1");
  }
  await restart();
  const http = async (body) => {
    const response = await fetch(worker.url, {
      method: "POST",
      headers: { "Content-Type": "application/octet-stream" },
      body,
    });
    return {
      code: response.status,
      data: new Uint8Array(await response.arrayBuffer()),
    };
  };
  for (const bad of [random(4097), random(32), join(prefix(1), random(144))]) {
    const { code, data } = await http(bad);
    assert.equal(code, 400);
    assert.equal(data.length, 0);
  }
  const post = async (body) => {
    const { code, data } = await http(body);
    assert.equal(code, 200);
    parse(data);
    return data;
  };
  const p = pair();
  const request = async (op, role = 0, body = u(), signer) =>
    p.request(await post(p.ask(op, role)), op, role, body, signer);
  const send = async (...args) => post(await request(...args));
  const ok = async (...args) => assert.equal((await send(...args))[6], 0);
  await ok(1, 0, p.reg);
  await restart();
  const other = identity();
  const second = join(prefix(2), p.reg, other.key, u(1), random(80));
  const claims = await Promise.all([
    request(2, 1, p.claim),
    request(2, 1, second, other),
  ]);
  const results = await Promise.all(claims.map(post));
  const winner = results.findIndex((r) => r[6] === 0);
  assert.deepEqual(results.map((r) => r[6]).sort(), [0, 1]);
  const b = [p.b, other][winner],
    claim = [p.claim, second][winner];
  const confirm = join(prefix(3), p.reg, b.key, u(0), random(80));
  await restart();
  assert.ok(same((await send(5)).slice(122, 384), claim));
  await ok(3, 0, confirm);
  const h = hash(join(prefix(4), p.reg, b.key, claim, confirm));
  await ok(4, 0, p.approve(0, h));
  await restart();
  await ok(4, 1, b.sign(join(prefix(5), p.f, u(1), h)), b);
  assert.equal((await send(5))[9], 3);
  const note = p.note();
  note.set(hash(b.key), 54);
  const upload = await request(6, 0, note);
  assert.equal((await post(upload))[6], 0);
  await restart();
  assert.equal((await post(upload))[6], 1);
  assert.ok(same((await send(7, 1, u(), b)).slice(9), note));
  await ok(8, 1, join(u(0), note.slice(86, 102), hash(note)), b);
  await restart();
  await ok(6, 0, note);
  assert.equal((await send(7, 1, u(), b))[6], 4);
  assert.equal((await post(p.revoke(b)))[6], 0);
  assert.equal((await send(7))[6], 1);
});
test("storage failure rolls back consumption and queue writes together", (ctx) => {
  const { run, p, activate, db } = local(ctx);
  activate();
  const upload = p.request(run(p.ask(6)), 6, 0, p.note());
  db.exec(
    "CREATE TRIGGER fail BEFORE INSERT ON sends BEGIN SELECT RAISE(ABORT,'write failed'); END",
  );
  const before = reserved(db);
  assert.throws(() => run(upload), /write failed/);
  assert.equal(reserved(db), before);
  for (let i = 0; i < 3; i++) assert.equal(run(p.ask(7))[4], 8);
  assert.equal(run(p.ask(7))[6], 2);
  assert.equal(db.prepare("SELECT count(*) n FROM notes").get().n, 0);
  db.exec("DROP TRIGGER fail");
  assert.equal(run(upload)[6], 0);
  assert.equal(run(upload)[6], 1);
});
test("a signed rejection spends its challenge", (ctx) => {
  const { run, p, ok } = local(ctx);
  ok(1, 0, p.reg);
  const token = run(p.ask(2, 1));
  const claim = p.claim.slice();
  claim[5] ^= 1;
  assert.equal(run(p.request(token, 2, 1, claim))[6], 1);
  assert.equal(run(p.request(token, 2, 1, p.claim))[6], 1);
  ok(2, 1, p.claim);
});
test("cleanup can use the reserve when new writes are full", (ctx) => {
  const { p, activate, ok, db, run } = local(ctx);
  activate();
  const note = p.note();
  ok(6, 0, note);
  db.exec(
    "WITH RECURSIVE rows(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM rows WHERE i<43000) INSERT INTO routes(f,state) SELECT randomblob(16),4 FROM rows",
  );
  assert.equal(run(p.ask(6))[6], 2);
  ok(8, 1, join(u(0), note.slice(86, 102), hash(note)));
  assert.equal(db.prepare("SELECT count(frame) n FROM notes").get().n, 0);
});

const week = 604800;
function routeCount(db) {
  return db.prepare("SELECT count(*) n FROM routes").get().n;
}
for (const role of [0, 1]) {
  test(`role ${role} revokes an unconfirmed claim and frees the pending slot`, (ctx) => {
    const { p, run, ok, db, store, call } = local(ctx);
    ok(1, 0, p.reg);
    ok(2, 1, p.claim);
    const revoke = [p.a, p.b][role].sign(
      join(prefix(10), p.f, u(role), p.a.key, p.b.key),
    );
    assert.equal(run(revoke, now + 1)[6], 0);
    assert.equal(
      db
        .prepare(
          "SELECT count(*) n FROM routes WHERE state<3 OR claim IS NOT NULL",
        )
        .get().n,
      0,
    );
    assert.equal(call(3, 0, p.confirm, now + 2)[6], 3);
    assert.equal(run(revoke, now + week)[6], 0);
    assert.equal(routeCount(db), 1);
    store.sweep(now + 1 + week);
    assert.equal(routeCount(db), 0);
    assert.equal(call(1, 0, p.reg, now + 1 + week)[6], 3);
  });
}
test("cancellation starts a single seven-day deadline before invite expiry", (ctx) => {
  const { p, ok, db, store, run } = local(ctx);
  ok(1, 0, p.reg);
  ok(2, 1, p.claim);
  ok(9, 0, u(), now + 4);
  ok(9, 1, u(), now + 6);
  assert.equal(run(p.revoke(), now + 10)[6], 0);
  store.sweep(now + week + 3);
  assert.equal(routeCount(db), 1);
  assert.equal(store.next(), now + week + 4);
  store.sweep(now + week + 4);
  assert.equal(routeCount(db), 0);
});
test("unfinished expiry uses the original deadline even after a late sweep", (ctx) => {
  const { p, ok, db, store, call } = local(ctx);
  ok(1, 0, p.reg);
  ok(2, 1, p.claim);
  store.sweep(now + week + 599);
  assert.equal(routeCount(db), 1);
  store.sweep(now + week + 600);
  assert.equal(routeCount(db), 0);
  assert.equal(call(1, 0, p.reg, now + week + 600)[6], 3);
});
test("active routes survive until seven days after their first revocation", (ctx) => {
  const { p, activate, ok, db, store, run } = local(ctx);
  activate();
  const later = now + 2 * week;
  store.sweep(later);
  ok(6, 0, p.note(0, later), later);
  assert.equal(run(p.revoke(), later)[6], 0);
  assert.equal(run(p.revoke(), later + week - 1)[6], 0);
  assert.equal(routeCount(db), 1);
  store.sweep(later + week);
  assert.equal(routeCount(db), 0);
});
test("legacy tombstones get one deadline across restarts", (ctx) => {
  const before = Math.floor(Date.now() / 1000);
  const { db, storage, store } = local(ctx, (db) => {
    db.exec(
      "CREATE TABLE routes(f BLOB PRIMARY KEY, invite BLOB UNIQUE, a BLOB, b BLOB, reg BLOB, claim BLOB, confirmation BLOB, approvalA BLOB, approvalB BLOB, state INTEGER, deadline INTEGER)",
    );
    db.exec(
      "INSERT INTO routes(f,state) VALUES(randomblob(16),4),(randomblob(16),3)",
    );
  });
  const due = store.next();
  assert.ok(
    due >= before + week && due <= Math.floor(Date.now() / 1000) + week,
  );
  assert.equal(reserved(db), 65536 + 2 * 1536);
  const reopened = new Store(storage);
  assert.equal(reopened.next(), due);
  reopened.sweep(due);
  assert.equal(reserved(db), 65536 + 1536);
  assert.equal(routeCount(db), 1);
  assert.equal(db.prepare("SELECT state FROM routes").get().state, 3);
});

test("unacknowledged frames rotate without deletion", (ctx) => {
  const { p, activate, call, ok, db } = local(ctx);
  activate();
  const first = p.note(),
    second = p.note();
  ok(6, 0, first);
  ok(6, 0, second);
  for (const expected of [first, second, first])
    assert.ok(same(call(7, 1).slice(9), expected));
  assert.equal(db.prepare("SELECT count(frame) n FROM notes").get().n, 2);
});

test("two idle Macs stay below 40 percent of each free daily quota", async (ctx) => {
  const dir = mkdtempSync(tmpdir() + "/meter-");
  const worker = await start(0, dir, "test/meter.ts");
  ctx.after(async () => {
    await worker.close();
    rmSync(dir, { recursive: true, force: true });
  });
  const p = pair();
  const counts = { requests: 0, rowsRead: 0, rowsWritten: 0, alarms: 0 };
  const post = async (body) => {
    const r = await fetch(worker.url, {
      method: "POST",
      headers: { "content-type": "application/octet-stream" },
      body,
    });
    assert.equal(r.status, 200);
    counts.requests++;
    for (const k of ["rowsRead", "rowsWritten", "alarms"]) {
      assert.ok(r.headers.has(k));
      counts[k] += Number(r.headers.get(k));
    }
    return new Uint8Array(await r.arrayBuffer());
  };
  const send = async (op, role, body, status = 0) => {
    const nonce = await post(p.ask(op, role));
    assert.equal(nonce[4], 8);
    assert.equal((await post(p.request(nonce, op, role, body)))[6], status);
  };
  await send(1, 0, p.reg);
  assert.equal(counts.alarms, 1);
  await send(2, 1, p.claim);
  await send(3, 0, p.confirm);
  for (const role of [0, 1]) await send(4, role, p.approve(role));
  for (const key of Object.keys(counts)) counts[key] = 0;
  await send(7, 0, u(), 4);
  ctx.diagnostic("single idle poll " + JSON.stringify(counts));
  assert.equal(counts.alarms, 0);
  assert.equal(counts.requests, 2);
  assert.ok(counts.rowsWritten >= 2 && counts.rowsRead > 0);
  const emptyReads = counts.rowsRead;
  for (const key of Object.keys(counts)) counts[key] = 0;
  const seeded = await fetch(worker.url, {
    method: "POST",
    headers: { "content-type": "application/octet-stream" },
    body: u(0),
  });
  assert.equal(await seeded.text(), "1400");
  await send(7, 0, u(), 4);
  ctx.diagnostic(
    "single idle poll with 1400 kept notes " + JSON.stringify(counts),
  );
  assert.ok(counts.rowsRead <= emptyReads + 4);
  for (const key of Object.keys(counts)) counts[key] = 0;
  const first = await post(p.ask(7, 0));
  const second = await post(p.ask(7, 1));
  assert.equal((await post(p.request(first, 7, 0)))[6], 4);
  assert.equal((await post(p.request(second, 7, 1)))[6], 4);
  ctx.diagnostic("overlapping pair " + JSON.stringify(counts));
  const rounds = Math.ceil(86400 / 14);
  const alarms = 1440;
  const daily = {
    worker: rounds * counts.requests,
    object: rounds * counts.requests + alarms,
    writes: rounds * (counts.rowsWritten + counts.alarms) + alarms,
    reads: rounds * (counts.rowsRead + counts.requests) + alarms * 100,
  };
  ctx.diagnostic("daily budget " + JSON.stringify(daily));
  assert.equal(counts.alarms, 0);
  assert.equal(counts.requests, 4);
  assert.ok(daily.worker < 40000 && daily.object < 40000);
  assert.ok(daily.writes < 40000);
  assert.ok(daily.reads < 2000000);
});

test("edge isolates environments and limits callers despite forged forwarding headers", async (ctx) => {
  const dir = mkdtempSync(tmpdir() + "/edge-");
  const worker = await start(0, dir, "test/edge.ts");
  ctx.after(async () => {
    await worker.close();
    rmSync(dir, { recursive: true, force: true });
  });
  const p = pair();
  const ask = async (source, env = 1) => {
    const body = p.ask(7);
    body[3] = env;
    const r = await fetch(worker.url, {
      method: "POST",
      headers: {
        "Content-Type": "application/octet-stream",
        "test-caller": source,
        "x-forwarded-for": crypto.randomUUID(),
        "cf-connecting-ip": "192.0.2.100",
        "x-paper-source": crypto.randomUUID(),
      },
      body,
    });
    if (r.status !== 200) return r.status;
    const data = new Uint8Array(await r.arrayBuffer());
    assert.equal(data[3], 1);
    return data[4] === 8 ? 8 : data[6];
  };
  assert.equal(await ask("192.0.2.3", 0), 400);
  assert.equal(await ask("bogus"), 400);
  for (let i = 0; i < 4; i++) assert.equal(await ask("192.0.2.3"), 8);
  assert.equal(await ask("192.0.2.3"), 2);
  assert.equal(await ask("192.0.2.4"), 8);
  for (let i = 0; i < 4; i++) assert.equal(await ask("2001:db8::" + i), 8);
  assert.equal(await ask("2001:0db8:0:0::f"), 2);
  assert.equal(await ask("2001:db8:0:1::1"), 8);
});

test("loopback ignores caller headers and refuses hosted frames", async (ctx) => {
  const dir = mkdtempSync(tmpdir() + "/loopback-");
  const worker = await start(0, dir);
  ctx.after(async () => {
    await worker.close();
    rmSync(dir, { recursive: true, force: true });
  });
  const p = pair();
  const ask = async (i, environment = 0) => {
    const body = p.ask(7, i % 2);
    body[3] = environment;
    const r = await fetch(worker.url, {
      method: "POST",
      body,
      headers: {
        "content-type": "application/octet-stream",
        "cf-connecting-ip": "192.0.2." + i,
        "x-paper-source": crypto.randomUUID(),
      },
    });
    if (r.status !== 200) return r.status;
    const data = new Uint8Array(await r.arrayBuffer());
    return data[4] === 8 ? 8 : data[6];
  };
  assert.equal(await ask(1, 1), 400);
  for (let i = 1; i <= 4; i++) assert.equal(await ask(i), 8);
  assert.equal(await ask(5), 2);
});

test("hosted parsing refuses local signed requests and nested challenges", () => {
  const { ask, request } = pair();
  const challenge = join(prefix(8), random(32), seconds(now + 60));
  const data = request(challenge, 7);
  assert.throws(() => parse(data, 9, 1));
  data[3] = 1;
  assert.throws(() => parse(data, 9, 1));
  assert.throws(() => parse(ask(7), 7, 1));
});
