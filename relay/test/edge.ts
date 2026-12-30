import worker from "../src/index.ts";
export { Relay } from "../src/index.ts";

let secret: string;
function key() {
  return (secret ??= crypto.getRandomValues(new Uint8Array(32)).join("-"));
}
export default {
  fetch(request: Request, env: Parameters<typeof worker.fetch>[1]) {
    const incoming = new Request("https://example.invalid/", request);
    incoming.headers.set(
      "CF-Connecting-IP",
      request.headers.get("test-caller") ?? "192.0.2.1",
    );
    return worker.fetch(incoming, {
      ...env,
      PAPER_ENV: "hosted",
      SOURCE_KEY: key(),
    });
  },
};
