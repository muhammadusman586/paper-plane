import { DurableObject } from "cloudflare:workers";
import { Store } from "./store.ts";

interface Env {
  RELAY: DurableObjectNamespace<Relay>;
}
const failure = () => new Response(null, { status: 400 });

export class Relay extends DurableObject<Env> {
  private service = new RelayService(this.ctx.storage);
  async fetch(request: Request) {
    return this.service.fetch(request);
  }
  async alarm() {
    return this.service.alarm();
  }
}
export class RelayService {
  private store: Store;
  private storage: DurableObjectStorage;
  constructor(storage: DurableObjectStorage) {
    this.storage = storage;
    this.store = new Store(storage);
  }
  private async schedule() {
    const scheduled = await this.storage.getAlarm();
    const due = this.store.next();
    if (due === null) return;
    const at = Math.min(due * 1000, Date.now() + 60000);
    if (scheduled === null || scheduled > at) await this.storage.setAlarm(at);
  }
  async alarm() {
    const storage = this.storage;
    storage.transactionSync(() =>
      this.store.sweep(Math.floor(Date.now() / 1000)),
    );
    await this.schedule();
    await storage.sync();
  }
  async fetch(request: Request) {
    try {
      const data = new Uint8Array(await request.arrayBuffer());
      const storage = this.storage;
      const response = this.store.handle(
        data,
        "127.0.0.1",
        Math.floor(Date.now() / 1000),
      );
      await this.schedule();
      await storage.sync();
      return new Response(response, {
        headers: {
          "Content-Type": "application/octet-stream",
          "Cache-Control": "no-store",
        },
      });
    } catch {
      return failure();
    }
  }
}
export default {
  async fetch(request: Request, env: Env) {
    try {
      if (
        request.method !== "POST" ||
        new URL(request.url).pathname !== "/" ||
        request.headers.get("content-type") !== "application/octet-stream" ||
        request.headers.has("content-encoding")
      )
        return failure();
      const reader = request.body?.getReader();
      if (!reader) return failure();
      const data = new Uint8Array(4096);
      let n = 0;
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        if (value.length > 4096 - n) {
          await reader.cancel();
          return failure();
        }
        data.set(value, n);
        n += value.length;
      }
      const stub = env.RELAY.get(env.RELAY.idFromName("local-v1"));
      return await stub.fetch("https://relay/", {
        method: "POST",
        body: data.slice(0, n),
      });
    } catch {
      return failure();
    }
  },
};
