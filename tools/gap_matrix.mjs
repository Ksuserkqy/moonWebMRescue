// Frame boundaries, times and hashes arrive from an independent ffprobe pass.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import "../_build/js/release/build/web/web.js";

const {full, offsets, groups} = JSON.parse(readFileSync(0, "utf8"));
const parts = Array.from({length:16}, (_, i) => {
  const file = "fixtures/chrome/voyage/chunks/" + String(i).padStart(3, "0") + ".bin";
  const bytes = new Uint8Array(readFileSync(file));
  assert.equal(bytes.length, offsets[i+1] - offsets[i]);
  return bytes;
});
const empty = new Uint8Array();
const total = offsets.at(-1);
const stats = [false, true].map(keepPrefix => ({keepPrefix, cases:0, withMedia:0, segments:0,
  packets:0, maxSegments:0}));
let more = 0;

// A live cluster needs all its bytes and the next four-byte sibling ID,
// except at the original end. A prefix has to follow an observed boundary.
function expected(missing, prefix) {
  if (missing.includes(0)) return [];
  const spans = [];
  for (const [index, g] of groups.entries()) {
    const nextGap = missing.find(i => offsets[i+1] > g.start);
    const limit = nextGap === undefined ? total : offsets[nextGap];
    const complete = limit >= Math.min(total, g.end + 4);
    const adjacent = spans.at(-1)?.end === g.start;
    if (!complete && (!prefix || (index !== 0 && !adjacent))) continue;
    const packets = complete ? g.packets : g.packets.filter(([end]) => end <= limit);
    if (!packets.length) continue;
    if (!adjacent) spans.push({start:g.start, clusters:[]});
    const span = spans.at(-1);
    span.end = packets.at(-1)[0];
    span.clusters.push({start:g.start, end:span.end, packets, prefix:!complete});
  }
  return spans;
}

function check(mask, missing, slots, counts) {
  const {keepPrefix} = counts;
  const want = expected(missing, keepPrefix);
  const {report} = JSON.parse(webmRescue.inspect(slots, keepPrefix, []));
  assert.deepEqual(report.missing, missing);
  assert.equal(report.segments.length, want.length);
  assert.equal(webmRescue.output(want.length, () => assert.fail("out of bounds")), false);
  assert.equal(report.keep_prefix, keepPrefix);
  if (!missing.includes(0)) {
    assert.deepEqual(report.gaps.flatMap(g => g.missing), missing);
  }
  assert.equal(report.error ?? null, want.length ? null : missing.includes(0) ? "missing_header" : "no_keyframe");
  counts.cases++;
  counts.maxSegments = Math.max(counts.maxSegments, want.length);
  counts.withMedia += +(want.length > 0);
  let n = 0;
  function checkSpan(source, start, end) {
    const {first_chunk:a, first_offset:p, last_chunk:b, end_offset:q} = source;
    assert.ok(p >= 0 && p < slots[a].length && q > 0 && q <= slots[b].length);
    assert.equal(offsets[a] + p, start);
    assert.equal(offsets[b] + q, end);
    assert.equal(source.bytes, end - start);
    for (let j = a; j <= b; j++) assert.ok(!(mask & (1 << j)));
  }
  for (const [i, segment] of report.segments.entries()) {
    const span = want[i];
    checkSpan(segment.source, span.start, span.end);
    assert.equal(segment.clusters.length, span.clusters.length);
    assert.equal(segment.start_ms, span.clusters[0].packets[0][1]);
    assert.equal(segment.last_ms, span.clusters.at(-1).packets.at(-1)[1]);
    const parts = [];
    assert.equal(webmRescue.output(i, (raw, offset, size) => {
      parts.push(raw.subarray(offset, offset + size));
    }), true);
    assert.equal(parts.length, 2);
    assert.equal(parts[1].length, span.end - span.start);
    assert.equal(webmRescue.begin(i), true);
    let frames = 0;
    for (const [j, cluster] of segment.clusters.entries()) {
      const g = span.clusters[j];
      checkSpan(cluster.source, g.start, g.end);
      assert.equal(cluster.boundary === "prefix", g.prefix);
      assert.equal(cluster.frames, g.packets.length);
      for (const [k, [, pts, sha]] of g.packets.entries()) {
        const found = webmRescue.next((kind, ms, key, raw, offset, size) => {
          assert.equal(kind, "video");
          assert.equal(ms, pts);
          assert.equal(key, k === 0);
          const payload = raw.subarray(offset, offset + size);
          assert.equal(createHash("sha256").update(payload).digest("hex"), sha);
        });
        assert.ok(found);
        frames++;
      }
    }
    assert.equal(webmRescue.next(() => {}), false);
    assert.equal(segment.frames, frames);
    n += frames;
    counts.segments++;
  }
  counts.packets += n;
  return n;
}

for (let mask = 0; mask < (1 << parts.length); mask++) {
  const missing = [];
  for (let i = 0; i < parts.length; i++) if (mask & (1 << i)) missing.push(i);
  // CI covers all single and double losses, their complements, and separated bursts.
  if (!full && missing.length > 2 && missing.length < 14 &&
      ![0x2060, 0x2094, 0x3c3c, 0x5555, 0xaaaa].includes(mask)) continue;
  const slots = parts.map((v, i) => mask & (1 << i) ? empty : v);
  try {
    const a = check(mask, missing, slots, stats[0]);
    const b = check(mask, missing, slots, stats[1]);
    assert.ok(b >= a);
    more += +(b > a);
  } catch (error) {
    console.error({mask, missing});
    throw error;
  }
}
assert.equal(stats[0].cases, full ? 65536 : 279);
assert.equal(stats[1].cases, stats[0].cases);
console.log(JSON.stringify({stats, more}));
