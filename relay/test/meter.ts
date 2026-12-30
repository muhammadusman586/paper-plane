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
