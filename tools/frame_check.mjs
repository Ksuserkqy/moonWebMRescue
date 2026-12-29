// Verify random access independently of the browser player and its color conversion.
// Run from the project root after building the JS release target.
import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {readFileSync} from "node:fs";
import "../_build/js/release/build/web/web.js";

const slots = ["000", "001", null, "003", "004"].map(name => name ?
  new Uint8Array(readFileSync("fixtures/chunks/" + name + ".bin")) : new Uint8Array());
const engine = globalThis.webmRescue;
const {report} = JSON.parse(engine.inspect(slots, false, []));
assert.deepEqual(report.missing, [2]);

// Only the external decoder reads the original. Hash native decoded planes
// at millisecond resolution, before scaling or conversion to RGB.
function decode(input) {
  const result = execFileSync("ffmpeg", ["-nostdin", "-v", "error", "-xerror", "-copyts",
    "-c:v", "libvpx", "-i", input ? "pipe:0" : "fixtures/complete.webm", "-map", "0:v:0",
    "-fps_mode", "passthrough", "-enc_time_base", "1:1000", "-f", "framehash", "-hash", "sha256", "-"],
    {input, encoding:"utf8"});
  assert.match(result, /#tb 0: 1\/1000/);
  return result.split("\n").filter(s => s.startsWith("0,")).map(line => {
    const fields = line.split(",").map(s => s.trim());
    return {ms:Number(fields[2]), hash:fields.at(-1)};
  });
}

// IVF carries just the submitted VP8 packets. This test envelope supplies no
// decoder state, container key flags or packets from an earlier invocation.
function ivf(packets) {
  const header = Buffer.alloc(32);
  header.write("DKIF");
  header.writeUInt16LE(header.length, 6);
  header.write("VP80", 8);
  header.writeUInt16LE(report.video.width, 12);
  header.writeUInt16LE(report.video.height, 14);
  header.writeUInt32LE(1000, 16);
  header.writeUInt32LE(1, 20);
  header.writeUInt32LE(packets.length, 24);
  const parts = [header];
  for (const {ms, bytes} of packets) {
    const info = Buffer.alloc(12);
    info.writeUInt32LE(bytes.length);
    info.writeBigUInt64LE(BigInt(ms), 4);
    parts.push(info, bytes);
  }
  return Buffer.concat(parts);
}

const original = decode();
assert.equal(original.length, 25);
let checked = 0;
for (const [i, target] of original.entries()) {
  assert.equal(target.ms, i * 200);
  const window = JSON.parse(engine.neighbors(target.ms));
  const packets = [];
  const found = engine.picture(target.ms, (kind, ms, key, raw, offset, length) => {
    assert.equal(kind, "video");
    assert.equal(key, packets.length === 0);
    packets.push({ms, bytes:raw.subarray(offset, offset + length)});
    return true;
  });
  if (i >= 10 && i < 15) {
    assert.equal(found, false);
    assert.equal(packets.length, 0);
    assert.equal(window.exact, undefined);
    assert.deepEqual([window.before.pts_ms, window.after.pts_ms], [1800,3000]);
    continue;
  }
  assert.equal(found, true);
  assert.equal(window.exact.pts_ms, target.ms);
  // This fixture has one keyframe per five pictures.
  const expected = original.slice(i - i % 5, i + 1);
  assert.deepEqual(packets.map(p => p.ms), expected.map(p => p.ms));
  assert.deepEqual(decode(ivf(packets)), expected);
  checked++;
}
assert.equal(checked, 20);
console.log("PASS  20 independent VP8 seeks match reference timestamps and decoded SHA-256, 5 gap times yield no packets");
