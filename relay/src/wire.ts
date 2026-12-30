import { ed25519 } from "@noble/curves/ed25519.js";
import { sha256 } from "@noble/hashes/sha2.js";

export const hash = (data: Uint8Array) => sha256(data);
export function signed(data: Uint8Array, keys: Uint8Array) {
  return (
    keys.length === 64 &&
    ed25519.verify(data.slice(-64), data.slice(0, -64), keys.slice(32), {
      zip215: false,
    })
  );
}
export function join(...parts: Uint8Array[]) {
  const bytes = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let offset = 0;
  for (const part of parts) {
    bytes.set(part, offset);
    offset += part.length;
  }
  return bytes;
}
export const prefix = (type: number, environment = 0) =>
  Uint8Array.of(80, 80, 1, environment, type);
export const same = (a: Uint8Array, b: Uint8Array) =>
  a.length === b.length && a.every((v, i) => v === b[i]);
const view = (d: Uint8Array) =>
  new DataView(d.buffer, d.byteOffset, d.byteLength);
export const time = (d: Uint8Array, i: number) =>
  Number(view(d).getBigUint64(i));
export function challenge(now: number, environment = 0) {
  const d = join(
    prefix(8, environment),
    crypto.getRandomValues(new Uint8Array(32)),
    new Uint8Array(8),
  );
  view(d).setBigUint64(37, BigInt(now + 60));
  return d;
}
export function result(
  op: number,
  status = 0,
  body: Uint8Array = new Uint8Array(),
  environment = 0,
) {
  return join(
    prefix(11, environment),
    Uint8Array.of(op, status, body.length >> 8, body.length),
    body,
  );
}
function requireWire(valid: boolean) {
  if (!valid) throw new Error("Malformed");
}
function registration(d: Uint8Array) {
  requireWire(
    d.length === 112 &&
      view(d).getBigUint64(40) - view(d).getBigUint64(32) === 600n,
  );
}
function status(d: Uint8Array, environment: number) {
  requireWire(d.length === 873 && d[0] <= 4);
  const reg = d.slice(1, 113),
    claim = d.slice(113, 375),
    confirmation = d.slice(375, 637),
    a = d.slice(637, 755),
    b = d.slice(755);
  registration(reg);
  const [c, f, x, y] = [claim, confirmation, a, b].map((slot) =>
    slot.some(Boolean),
  );
  requireWire(
    (!f || c) &&
      (!(x || y) || f) &&
      [!c, c && !f, f && !(x && y), x && y, true][d[0]],
  );
  if (c)
    requireWire(
      parse(claim, 2, environment) === 2 && same(claim.slice(5, 117), reg),
    );
  if (f)
    requireWire(
      parse(confirmation, 3, environment) === 3 &&
        same(claim.slice(5, 181), confirmation.slice(5, 181)),
    );
  for (const [role, approval] of [a, b].entries()) {
    if (approval.some(Boolean)) {
      parse(approval, 5, environment);
      requireWire(
        approval[21] === role && same(approval.slice(5, 21), reg.slice(16, 32)),
      );
    }
  }
}
const lengths = [0, 112, 262, 262, 118, 0, 1192, 0, 49, 0];
export function parse(d: Uint8Array, type = d[4], environment = 0): number {
  const n = d.length,
    role = d[21],
    op = d[22];
  requireWire(
    n >= 5 && n <= 4096 && same(d.slice(0, 5), prefix(type, environment)),
  );
  switch (type) {
    case 1:
    case 2:
    case 3:
      requireWire(type === 1 ? n === 149 : n === 262 && d[181] === 3 - type);
      registration(d.slice(5, 117));
      break;
    case 5:
    case 10:
      requireWire(n === (type === 5 ? 118 : 214) && role < 2);
      break;
    case 6: {
      requireWire(n === 1192 && role < 2);
      const duration = view(d).getBigUint64(110) - view(d).getBigUint64(102);
      requireWire(duration > 0n && duration <= 604800n);
      break;
    }
    case 8:
      requireWire(n === 45);
      break;
    case 7:
    case 9: {
      requireWire(
        n >= 23 &&
          role < 2 &&
          op >= 1 &&
          op <= 9 &&
          (op > 3 || role === Number(op === 2)),
      );
      if (type === 7) {
        requireWire(n === 23);
        break;
      }
      requireWire(
        n === 134 + lengths[op] && view(d).getUint16(68) === lengths[op],
      );
      parse(d.slice(23, 68), 8, environment);
      const body = d.slice(70, -64);
      if (op === 1) registration(body);
      if (op === 2 || op === 3 || op === 4 || op === 6)
        parse(body, op === 4 ? 5 : op, environment);
      if (op <= 3) {
        const start = op === 1 ? 16 : 21;
        requireWire(same(body.slice(start, start + 16), d.slice(5, 21)));
      }
      if (op === 4 || op === 6)
        requireWire(same(body.slice(5, 22), d.slice(5, 22)));
      if (op === 8) requireWire(body[0] === 1 - role);
      break;
    }
    case 11:
      requireWire(
        n >= 9 &&
          d[5] >= 1 &&
          d[5] <= 10 &&
          d[6] <= 4 &&
          view(d).getUint16(7) === n - 9,
      );
      if (!d[6] && d[5] === 5) status(d.slice(9), environment);
      else if (!d[6] && d[5] === 7) parse(d.slice(9), 6, environment);
      else requireWire(n === 9);
      break;
    default:
      throw new Error("Malformed");
  }
  return type;
}
