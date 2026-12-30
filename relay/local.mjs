import { build } from "esbuild";
import { Log, LogLevel, Miniflare } from "miniflare";
import { pathToFileURL } from "node:url";

export async function start(
  port,
  resourcePersistencePath,
  entry = "src/index.ts",
) {
  const bundle = await build({
    entryPoints: [entry],
    bundle: true,
    format: "esm",
    external: ["cloudflare:workers"],
    write: false,
  });
  const worker = new Miniflare({
    host: "127.0.0.1",
    port,
    resourcePersistencePath,
    log: new Log(LogLevel.NONE),
    logRequests: false,
    cf: false,
    telemetry: { enabled: false },
    enableDevRegistry: false,
    workers: [
      {
        config: {
          name: "relay",
          compatibilityDate: "2026-06-01",
          manifest: {
            mainModule: "worker.mjs",
            modulesRoot: process.cwd(),
            modules: {
              "worker.mjs": {
                type: "esm",
                contents: bundle.outputFiles[0].text,
              },
            },
          },
          env: {
            PAPER_ENV: {
              type: "text",
              value: entry === "test/edge.ts" ? "hosted" : "local",
            },
            RELAY: {
              type: "durable-object",
              worker: "relay",
              exportName: "Relay",
            },
          },
          exports: { Relay: { type: "durable-object", storage: "sqlite" } },
        },
        dev: { rootPath: process.cwd() },
      },
    ],
  });
  try {
    const url = await worker.ready;
    return { url, close: () => worker.dispose() };
  } catch (error) {
    await worker.dispose();
    throw error;
  }
}
if (
  process.argv[1] &&
  import.meta.url === pathToFileURL(process.argv[1]).href
) {
  const server = await start(8787, ".wrangler/local");
  console.log("Local relay ready");
  for (const signal of ["SIGINT", "SIGTERM"])
    process.once(signal, async () => {
      await server.close();
      process.exit(0);
    });
}
