import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { createServer, connect } from "node:net";
import { start } from "./local.mjs";
import { createHash } from "node:crypto";

const mode = process.argv[2];
const tag = createHash("sha256")
  .update(process.cwd())
  .digest("hex")
  .slice(0, 12);
const path = join(tmpdir(), "plane-" + tag + ".sock");
if (mode === "stop") {
  const control = connect(path);
  control.on("error", () => {
    console.error("No trial to stop.");
    process.exitCode = 1;
  });
  control.on("data", (data) => console.log(data.toString().trim()));
} else {
  const children = [];
  const root = await mkdtemp(join(tmpdir(), "plane-"));
  const server = createServer();
  let relay, socket;
  const { promise: stopped, resolve: stop } = Promise.withResolvers();
  const end = () => stop();
  process.once("SIGTERM", end);
  process.once("SIGINT", end);
  server.on("connection", (s) => {
    if (socket) return s.end();
    socket = s;
    s.on("error", () => {});
    stop();
  });
  try {
    server.listen(path);
    await once(server, "listening");
    relay = await start(0, join(root, "relay"));
    const address = "http://127.0.0.1:" + relay.url.port;
    const launch = async (name) => {
      const child = spawn(
        resolve("../.build/debug/PaperPlane"),
        mode === "check" ? ["--offscreen"] : [],
        {
          stdio: ["ignore", "pipe", "ignore"],
          env: {
            ...process.env,
            PAPER_TRIAL_DIR: join(root, name),
            PAPER_TRIAL_NAME: name,
            PAPER_RELAY: address,
          },
        },
      );
      const ended = once(child, "close");
      children.push({ child, ended });
      child.once("exit", end);
      const [data] = await once(child.stdout, "data");
      if (data.toString().trim() !== "ready") throw Error("Startup failed");
    };
    const timer = setTimeout(end, 15000);
    const ready = await Promise.race([
      Promise.all(["Ash", "Sky"].map(launch)).then(() => true),
      stopped,
    ]);
    clearTimeout(timer);
    if (!ready) throw Error("Startup failed");
    console.log("Ash and Sky ready on " + address);
    if (mode === "check") {
      const client = spawn("../trial", ["stop"], {
        stdio: ["ignore", "inherit", "inherit"],
      });
      client.on("error", end);
    }
    await stopped;
  } catch {
    console.error("Could not start the trial. Check for an existing copy.");
    process.exitCode = 1;
  } finally {
    for (const { child } of children)
      if (child.exitCode === null && !child.signalCode) child.kill("SIGTERM");
    await Promise.allSettled(children.map(({ ended }) => ended));
    await relay?.close();
    await rm(root, { recursive: true, force: true });
    server.close();
    socket?.end("Stopped both copies and the relay.\n");
  }
}
