import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { hash, parse, signed } from "../src/wire.ts";
const file = (name) => new Uint8Array(readFileSync("../Fixtures/v1/" + name));
const hex = (data) => Buffer.from(hash(data)).toString("hex");
const keys = {
  A: file("claim.bin").slice(53, 117),
  B: file("claim.bin").slice(117, 181),
};
for (const frame of JSON.parse(readFileSync("../Fixtures/v1/manifest.json"))) {
  test(frame.file, () => {
    const data = file(frame.file);
    assert.equal(data.length, frame.length);
    assert.equal(hex(data), frame.sha256);
    if (!frame.type) return assert.throws(() => parse(data));
    assert.equal(parse(data), frame.type);
    if (frame.signer) {
      assert.equal(frame.signedLength, data.length - 64);
      assert.equal(hex(data.slice(0, -64)), frame.signedSHA256);
      assert.ok(signed(data, keys[frame.signer]));
    }
  });
}
