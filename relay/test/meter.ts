import { DurableObject } from "cloudflare:workers";
import { RelayService } from "../src/index.ts";
export { default } from "../src/index.ts";

export class Relay extends DurableObject<unknown> {
  private service: RelayService;
  private cursors: ReturnType<SqlStorage["exec"]>[];
  private alarms: { count: number };
  constructor(ctx: DurableObjectState, env: unknown) {
    super(ctx, env);
    const cursors: ReturnType<SqlStorage["exec"]>[] = [];
    const alarms = { count: 0 };
    const storage = ctx.storage;
    const measured = {
      sql: {
        exec(q: string, ...args: unknown[]) {
          const cursor = storage.sql.exec(q, ...args);
          cursors.push(cursor);
          return cursor;
        },
      },
      transactionSync: storage.transactionSync.bind(storage),
      sync: storage.sync.bind(storage),
      getAlarm: storage.getAlarm.bind(storage),
      setAlarm(t: number) {
        alarms.count++;
        return storage.setAlarm(t);
      },
    };
    this.service = new RelayService(
      measured as unknown as DurableObjectStorage,
    );
    this.cursors = cursors;
    this.alarms = alarms;
  }
  async alarm() {
    return this.service.alarm();
  }
  async fetch(request: Request) {
    this.cursors.length = this.alarms.count = 0;
    const body = new Uint8Array(await request.clone().arrayBuffer());
    if (body.length === 1 && body[0] === 0) {
      this.ctx.storage.sql.exec(
        "WITH RECURSIVE kept(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM kept WHERE i<1400) INSERT INTO notes(f,direction,m,digest,forget) SELECT f,i%2,randomblob(16),randomblob(32),?+i*432 FROM routes,kept WHERE state=3",
        Math.floor(Date.now() / 1000) + 120,
      );
      const n = this.ctx.storage.sql
        .exec("SELECT count(*) AS n FROM notes")
        .one().n;
      return new Response(String(n));
    }
    const response = await this.service.fetch(request);
    for (const name of ["rowsRead", "rowsWritten"] as const)
      response.headers.set(
        name,
        String(this.cursors.reduce((n, c) => n + c[name], 0)),
      );
    response.headers.set("alarms", String(this.alarms.count));
    return response;
  }
}
