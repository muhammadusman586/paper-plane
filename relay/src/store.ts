import {
  challenge,
  hash,
  join,
  parse,
  prefix,
  result,
  same,
  signed,
  time,
} from "./wire.ts";

type Route = {
  f: ArrayBuffer;
  a: ArrayBuffer;
  b: ArrayBuffer | null;
  reg: ArrayBuffer | null;
  claim: ArrayBuffer | null;
  confirmation: ArrayBuffer | null;
  approvalA: ArrayBuffer | null;
  approvalB: ArrayBuffer | null;
  state: number;
  deadline: number | null;
};
const bytes = (value: ArrayBuffer | null, length = 0) =>
  value ? new Uint8Array(value) : new Uint8Array(length);
const week = 604800;
const cap = 63 * 1024 * 1024;
const schema = [
  "CREATE TABLE IF NOT EXISTS routes(f BLOB PRIMARY KEY, invite BLOB UNIQUE, a BLOB, b BLOB, reg BLOB, claim BLOB, confirmation BLOB, approvalA BLOB, approvalB BLOB, state INTEGER, deadline INTEGER, retire INTEGER)",
  "CREATE TABLE IF NOT EXISTS challenges(token BLOB PRIMARY KEY, tuple BLOB, source TEXT, deadline INTEGER) WITHOUT ROWID",
  "CREATE TABLE IF NOT EXISTS invites(source TEXT, deadline INTEGER)",
  "CREATE TABLE IF NOT EXISTS sends(f BLOB, deadline INTEGER)",
  "CREATE TABLE IF NOT EXISTS notes(f BLOB, direction INTEGER, m BLOB, digest BLOB, frame BLOB, deadline INTEGER, forget INTEGER, UNIQUE(f,direction,m))",
  "CREATE INDEX IF NOT EXISTS queued ON notes(f,direction) WHERE frame IS NOT NULL",
  ...["routes", "invites", "sends", "notes", "challenges"].map(
    (t) => "CREATE INDEX IF NOT EXISTS due_" + t + " ON " + t + "(deadline)",
  ),
  "CREATE INDEX IF NOT EXISTS retention ON notes(forget)",
  "CREATE INDEX IF NOT EXISTS traffic ON sends(f)",
  "CREATE INDEX IF NOT EXISTS invite_source ON invites(source)",
  "CREATE INDEX IF NOT EXISTS pending_routes ON routes(state) WHERE state<3",
  "CREATE TABLE IF NOT EXISTS usage(id INTEGER PRIMARY KEY, reserved INTEGER NOT NULL)",
];

export class Store {
  private sql: SqlStorage;
  private storage: DurableObjectStorage;
  private environment: number;
  private result(op: number, code = 0, body?: Uint8Array) {
    return result(op, code, body, this.environment);
  }
  constructor(storage: DurableObjectStorage, environment = 0) {
    this.environment = environment;
    this.storage = storage;
    this.sql = storage.sql;
    storage.transactionSync(() => {
      for (const statement of schema) this.sql.exec(statement);
      this.accounting();
      const columns = this.sql.exec("SELECT * FROM routes LIMIT 0").columnNames;
      if (!columns.includes("retire")) {
        this.sql.exec("ALTER TABLE routes ADD COLUMN retire INTEGER");
        this.sql.exec(
          "UPDATE routes SET retire=? WHERE state=4",
          Math.floor(Date.now() / 1000) + week,
        );
      }
      this.sql.exec(
        "CREATE INDEX IF NOT EXISTS route_retention ON routes(retire)",
      );
    });
  }
  private count(query: string, ...args: unknown[]) {
    return this.sql
      .exec<{ n: number }>("SELECT count(*) AS n FROM " + query, ...args)
      .one().n;
  }
  private accounting() {
    if (this.sql.exec("SELECT id FROM usage WHERE id=1").next().value) return;
    const charges = { routes: 1536, invites: 128, sends: 128, notes: 512 };
    let reserved = 65536 + 1200 * this.count("notes WHERE frame IS NOT NULL");
    for (const [table, size] of Object.entries(charges)) {
      reserved += size * this.count(table);
      for (const [action, sign, row] of [
        ["INSERT", "+", "NEW"],
        ["DELETE", "-", "OLD"],
      ]) {
        const frame =
          table === "notes" ? ` ${sign} 1200*(${row}.frame IS NOT NULL)` : "";
        this.sql.exec(
          `CREATE TRIGGER charge_${table}_${action} AFTER ${action} ON ${table} BEGIN UPDATE usage SET reserved=reserved${sign}${size}${frame} WHERE id=1; END`,
        );
      }
    }
    this.sql.exec(
      "CREATE TRIGGER charge_frame AFTER UPDATE OF frame ON notes WHEN (OLD.frame IS NULL) != (NEW.frame IS NULL) BEGIN UPDATE usage SET reserved=reserved+CASE WHEN NEW.frame IS NULL THEN -1200 ELSE 1200 END WHERE id=1; END",
    );
    this.sql.exec("INSERT INTO usage VALUES(1,?)", reserved);
  }
  private outstanding?: { total: number; sources: Map<string, number> };

  private challenges() {
    if (this.outstanding) return this.outstanding;
    const sources = new Map<string, number>();
    const rows = this.sql
      .exec<{ source: string }>("SELECT source FROM challenges")
      .toArray();
    for (const { source } of rows)
      sources.set(source, (sources.get(source) ?? 0) + 1);
    return (this.outstanding = { total: rows.length, sources });
  }

  private transaction<T>(work: () => T) {
    try {
      return this.storage.transactionSync(work);
    } catch (error) {
      this.outstanding = undefined;
      throw error;
    }
  }

  private room(extra: number, cleanup = false) {
    const { reserved } = this.sql
      .exec<{ reserved: number }>("SELECT reserved FROM usage WHERE id=1")
      .one();
    return (
      reserved + this.challenges().total * 256 + extra <=
      cap + (cleanup ? 1024 * 1024 : 0)
    );
  }
  private release(source: string) {
    if (!this.outstanding) return;
    const { sources } = this.outstanding;
    const used = sources.get(source)!;
    if (used === 1) sources.delete(source);
    else sources.set(source, used - 1);
    this.outstanding.total--;
  }

  sweep(now: number) {
    this.transaction(() => {
      const expired = this.sql
        .exec<{ source: string }>(
          "DELETE FROM challenges WHERE deadline<=? RETURNING source",
          now,
        )
        .toArray();
      for (const { source } of expired) this.release(source);
      for (const table of ["invites", "sends"])
        this.sql.exec("DELETE FROM " + table + " WHERE deadline<=?", now);
      this.sql.exec(
        "UPDATE routes SET retire=CASE WHEN state<3 THEN deadline+? ELSE retire END,state=CASE WHEN state=3 THEN 3 ELSE 4 END,reg=NULL,claim=NULL,confirmation=NULL,approvalA=NULL,approvalB=NULL,deadline=NULL WHERE deadline<=?",
        week,
        now,
      );
      this.sql.exec("DELETE FROM routes WHERE retire<=?", now);
      this.sql.exec(
        "UPDATE notes SET frame=NULL,deadline=NULL WHERE deadline<=?",
        now,
      );
      this.sql.exec("DELETE FROM notes WHERE forget<=?", now);
    });
  }
  next() {
    let next: number | null = null;
    for (const [table, column] of [
      ["challenges", "deadline"],
      ["routes", "deadline"],
      ["routes", "retire"],
      ["notes", "deadline"],
      ["notes", "forget"],
      ["sends", "deadline"],
      ["invites", "deadline"],
    ]) {
      const due = this.sql
        .exec<{ due: number | null }>(
          "SELECT min(" + column + ") due FROM " + table,
        )
        .one().due;
      if (due !== null && (next === null || due < next)) next = due;
    }
    return next;
  }
  private route(f: Uint8Array) {
    return this.sql.exec<Route>("SELECT * FROM routes WHERE f=?", f).next()
      .value;
  }
  private registrationLimited(source: string, route?: Route) {
    return (
      !route &&
      (this.count("invites WHERE source=?", source) >= 5 ||
        this.count("routes WHERE state<3") >= 32)
    );
  }
  private token(d: Uint8Array) {
    return (
      this.count(
        "challenges WHERE token=? AND tuple=?",
        d.slice(23, 68),
        d.slice(5, 23),
      ) === 1
    );
  }
  handle(d: Uint8Array, source: string, now: number) {
    const type = parse(d, d[4], this.environment);
    if (![7, 9, 10].includes(type)) throw new Error("Unexpected");
    const op = type === 10 ? 10 : d[22],
      role = d[21],
      f = d.slice(5, 21),
      body = d.slice(70, -64);
    const reply = (code = 0) => this.result(op, code);
    this.sweep(now);
    const route = this.route(f);
    if (type === 7)
      return this.transaction(() => {
        const limit = this.challenges();
        const used = limit.sources.get(source) ?? 0;
        if (
          (op === 1 && this.registrationLimited(source, route)) ||
          (op === 6 && this.count("sends WHERE f=?", f) >= 30) ||
          limit.total >= 1024 ||
          used >= 4 ||
          !this.room(256, op === 8 || op === 9)
        )
          return reply(2);
        const token = challenge(now, this.environment);
        this.sql.exec(
          "INSERT INTO challenges VALUES(?,?,?,?)",
          token,
          d.slice(5),
          source,
          now + 60,
        );
        limit.sources.set(source, used + 1);
        limit.total++;
        return token;
      });
    if (type === 9) {
      if (time(d, 60) <= now) return reply(3);
      if (!this.token(d)) return reply(1);
    }
    const key =
      op === 1
        ? body.slice(48)
        : op === 2
          ? body.slice(117, 181)
          : bytes((role ? route?.b : route?.a) ?? null);
    if (!signed(d, key)) return reply(1);
    const approved = op !== 4 || signed(body, key);
    return this.transaction(() => {
      const current = this.route(f);
      if (type === 9) {
        if (!this.token(d) || time(d, 60) <= now) return reply(1);
        const { source: owner } = this.sql
          .exec<{ source: string }>(
            "DELETE FROM challenges WHERE token=? RETURNING source",
            d.slice(23, 68),
          )
          .one();
        this.release(owner);
      }
      if (!approved) return reply(1);
      if (op === 1) return this.register(f, body, source, now, current);
      if (!current) return reply(1);
      if (op === 2) return this.claim(f, body, now, current);
      const a = bytes(current.a),
        b = bytes(current.b);
      if (!same(key, role ? b : a)) return reply(1);
      if (op === 10) {
        if (!same(d.slice(22, 86), a) || !same(d.slice(86, 150), b))
          return reply(1);
        this.sql.exec("DELETE FROM notes WHERE f=?", f);
        this.sql.exec(
          "UPDATE routes SET state=4,retire=coalesce(retire,?),reg=NULL,claim=NULL,confirmation=NULL,approvalA=NULL,approvalB=NULL,deadline=NULL WHERE f=?",
          now + week,
          f,
        );
        return reply();
      }
      if ([3, 4, 5, 9].includes(op))
        return this.pair(f, body, now, current, op, role);
      if (current.state !== 3) return reply(1);
      return this.deliver(f, body, now, op, role, key, role ? a : b);
    });
  }
  private register(
    f: Uint8Array,
    body: Uint8Array,
    source: string,
    now: number,
    current?: Route,
  ) {
    const reply = (code = 0) => this.result(1, code);
    const key = body.slice(48);
    const expiry = time(body, 40);
    if (expiry <= now || time(body, 32) > now + 120) return reply(3);
    if (current)
      return reply(
        current.state !== 4 && same(bytes(current.reg), body) ? 0 : 1,
      );
    if (this.registrationLimited(source, current) || !this.room(1664))
      return reply(2);
    if (this.count("routes WHERE invite=?", body.slice(0, 16))) return reply(1);
    this.sql.exec(
      "INSERT INTO routes(f,invite,a,reg,state,deadline) VALUES(?,?,?,?,0,?)",
      f,
      body.slice(0, 16),
      key,
      body,
      expiry,
    );
    this.sql.exec("INSERT INTO invites VALUES(?,?)", source, now + 3600);
    return reply();
  }
  private claim(f: Uint8Array, body: Uint8Array, now: number, r: Route) {
    const reply = (code = 0) => this.result(2, code),
      key = body.slice(117, 181),
      a = bytes(r.a),
      reg = bytes(r.reg);
    if (!r.deadline || time(body, 37) > now + 120) return reply(3);
    if (
      !same(reg, body.slice(5, 117)) ||
      r.state === 4 ||
      same(a.slice(32), key.slice(32)) ||
      same(a.slice(0, 32), key.slice(0, 32))
    )
      return reply(1);
    if (r.state !== 0) return reply(same(bytes(r.claim), body) ? 0 : 1);
    this.sql.exec(
      "UPDATE routes SET state=1,b=?,claim=? WHERE f=? AND state=0",
      key,
      body,
      f,
    );
    return reply();
  }
  private pair(
    f: Uint8Array,
    body: Uint8Array,
    now: number,
    r: Route,
    op: number,
    role: number,
  ) {
    const reply = (code = 0) => this.result(op, code),
      reg = bytes(r.reg),
      b = bytes(r.b);
    if (op === 9) {
      if (r.state === 3) return reply(1);
      this.sql.exec(
        "UPDATE routes SET state=4,retire=coalesce(retire,?),claim=NULL,confirmation=NULL,approvalA=NULL,approvalB=NULL WHERE f=?",
        now + week,
        f,
      );
      return reply();
    }

    if (!r.deadline || time(reg, 32) > now + 120) return reply(3);
    const claim = bytes(r.claim, 262),
      confirmation = bytes(r.confirmation, 262);
    if (op === 5)
      return this.result(
        op,
        0,
        join(
          Uint8Array.of(r.state),
          reg,
          claim,
          confirmation,
          bytes(r.approvalA, 118),
          bytes(r.approvalB, 118),
        ),
      );
    if (r.state === 4) return reply(1);
    if (op === 3) {
      if (!r.claim || !same(body.slice(5, 181), claim.slice(5, 181)))
        return reply(1);
      if (r.confirmation) return reply(same(confirmation, body) ? 0 : 1);
      this.sql.exec(
        "UPDATE routes SET confirmation=?,state=2 WHERE f=?",
        body,
        f,
      );
      return reply();
    }
    if (
      !r.confirmation ||
      !same(
        body.slice(22, 54),
        hash(join(prefix(4, this.environment), reg, b, claim, confirmation)),
      )
    )
      return reply(1);
    const previous = role ? r.approvalB : r.approvalA;
    if (previous) return reply(same(bytes(previous), body) ? 0 : 1);
    this.sql.exec(
      "UPDATE routes SET approvalA=?,approvalB=?,state=? WHERE f=?",
      role ? r.approvalA : body,
      role ? body : r.approvalB,
      (role ? r.approvalA : r.approvalB) ? 3 : 2,
      f,
    );
    return reply();
  }
  private deliver(
    f: Uint8Array,
    body: Uint8Array,
    now: number,
    op: number,
    role: number,
    key: Uint8Array,
    peer: Uint8Array,
  ) {
    const reply = (code = 0) => this.result(op, code);
    if (op === 7) {
      const note = this.sql
        .exec<{ frame: ArrayBuffer; id: number }>(
          "SELECT rowid AS id, frame FROM notes WHERE f=? AND direction=? AND frame IS NOT NULL ORDER BY rowid LIMIT 1",
          f,
          1 - role,
        )
        .next().value;
      if (!note) return reply(4);
      this.sql.exec(
        "UPDATE notes SET rowid=(SELECT max(rowid)+1 FROM notes) WHERE rowid=?",
        note.id,
      );
      return this.result(op, 0, bytes(note.frame));
    }
    const direction = op === 6 ? role : body[0],
      m = op === 6 ? body.slice(86, 102) : body.slice(1, 17);
    const old = this.sql
      .exec<{ digest: ArrayBuffer }>(
        "SELECT digest FROM notes WHERE f=? AND direction=? AND m=?",
        f,
        direction,
        m,
      )
      .next().value;
    if (op === 8) {
      if (!old || !same(bytes(old.digest), body.slice(17))) return reply(1);
      this.sql.exec(
        "UPDATE notes SET frame=NULL,deadline=NULL WHERE f=? AND direction=? AND m=?",
        f,
        direction,
        m,
      );
      return reply();
    }
    const expiry = time(body, 110);
    if (expiry <= now || time(body, 102) > now + 120) return reply(3);
    const digest = hash(body);
    if (old) return reply(same(bytes(old.digest), digest) ? 0 : 1);
    if (
      !same(body.slice(22, 54), hash(key)) ||
      !same(body.slice(54, 86), hash(peer))
    )
      return reply(1);
    if (
      this.count("sends WHERE f=?", f) >= 30 ||
      this.count(
        "notes WHERE f=? AND direction=? AND frame IS NOT NULL",
        f,
        role,
      ) >= 100 ||
      !this.room(1840)
    )
      return reply(2);
    const deadline = Math.min(expiry, now + 604800);
    this.sql.exec(
      "INSERT INTO notes VALUES(?,?,?,?,?,?,?)",
      f,
      role,
      m,
      digest,
      body,
      deadline,
      expiry + 120,
    );
    this.sql.exec("INSERT INTO sends VALUES(?,?)", f, now + 60);
    return reply();
  }
}
