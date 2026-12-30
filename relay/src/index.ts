import { DurableObject } from "cloudflare:workers";
import { Store } from "./store.ts";

import { hmac } from "@noble/hashes/hmac.js";
import { sha256 } from "@noble/hashes/sha2.js";
import { bytesToHex, utf8ToBytes } from "@noble/hashes/utils.js";

interface Env {
  PAPER_ENV: "hosted" | "local";
  SOURCE_KEY?: string;
  RELAY: DurableObjectNamespace<Relay>;
}
const failure = () => new Response(null, { status: 400 });

function source(request: Request, env: Env) {
  if (env.PAPER_ENV === "local") return "loopback";
  if (
    env.PAPER_ENV !== "hosted" ||
    new URL(request.url).protocol !== "https:" ||
    !env.SOURCE_KEY ||
    env.SOURCE_KEY.length < 32
  )
    throw Error();
  const ip = request.headers.get("CF-Connecting-IP");
  if (!ip) throw Error();
  let group: string;
  if (ip.includes(":")) {
    if (!/^[a-fA-F0-9:.]+$/.test(ip)) throw Error();
    const canonical = new URL("https://[" + ip + "]/").hostname.slice(1, -1);
    const [head, tail] = canonical.split("::");
    const left = head ? head.split(":") : [];
    const right = tail ? tail.split(":") : [];
    group = [
      ...left,
      ...Array(8 - left.length - right.length).fill("0"),
      ...right,
    ]
      .slice(0, 4)
      .join(":");
  } else {
    if (
      !/^\d{1,3}(\.\d{1,3}){3}$/.test(ip) ||
      new URL("https://" + ip + "/").hostname !== ip
    )
      throw Error();
    group = ip;
  }
  return bytesToHex(
    hmac(sha256, utf8ToBytes(env.SOURCE_KEY), utf8ToBytes(group)),
  );
}

export class Relay extends DurableObject<Env> {
  private service = new RelayService(
    this.ctx.storage,
    this.env.PAPER_ENV === "hosted" ? 1 : 0,
  );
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
  constructor(storage: DurableObjectStorage, environment = 0) {
    this.storage = storage;
    this.store = new Store(storage, environment);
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
      const caller = request.headers.get("x-paper-source");
      if (!caller) return failure();
      const response = this.store.handle(
        data,
        caller,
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
      const caller = source(request, env);
      const stub = env.RELAY.get(env.RELAY.idFromName(env.PAPER_ENV + "-v1"));
      return await stub.fetch("https://relay/", {
        method: "POST",
        headers: { "x-paper-source": caller },
        body: data.slice(0, n),
      });
    } catch {
      return failure();
    }
  },
};
