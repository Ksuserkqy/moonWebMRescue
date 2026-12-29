// Deterministic failure paths. The offline Chrome test uses actual VP8 packets.
import {test} from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {runInNewContext} from "node:vm";

const source = readFileSync(new URL("../web/picture.js", import.meta.url), "utf8");
const size = {width:16, height:16};
const key = {pts:5, key:true, data:Uint8Array.of(0)};
const frames = [key, {...key, key:false, pts:91}];

function fixture(t, mode) {
  let open = 0, pending = 0;
  class Decoder {
    constructor({output, error}) { this.output = output; this.error = error; open++; }
    configure() {}
    decode(chunk) {
      if (mode === "reject") return this.error();
      if (mode === "stall" || (mode === "missing" && chunk.timestamp > 5000)) return;
      pending++;
      this.output({
        timestamp:chunk.timestamp + (mode === "late" ? 1 : 0),
        displayWidth:16, displayHeight:16,
        visibleRect:{...size, height:mode === "cropped" ? 12 : 16},
        close() { pending--; },
      });
    }
    flush() { return mode === "stall" ? new Promise(() => {}) : Promise.resolve(); }
    close() { open--; }
  }
  class Chunk { constructor({timestamp}) { this.timestamp = timestamp; } }
  const webmRescue = {
    picture(ms, emit) {
      const n = mode === "long" ? 481 : 1;
      for (let i = 0; i < n; i++) {
        if (!emit("video",ms + i,i === 0,key.data,0,mode === "huge" ? 16777217 : 1)) return false;
      }
      if (mode === "mixed") emit("alpha",ms + 1,true,key.data,0,1);
      return true;
    }
  };
  const api = runInNewContext(source + "\n({decodeToTarget, decodePicture})", {
    setTimeout, clearTimeout, VideoDecoder:Decoder, EncodedVideoChunk:Chunk, self:{}, webmRescue,
  });
  t.after(() => assert.deepEqual([open,pending], [0,0], mode));
  return api;
}

test("still extraction rejects wrong times, missing frames, wrong dimensions and decoder errors", async t => {
  const signal = new AbortController().signal;
  for (const [mode, reason] of [["late","timestamp"],["missing","count"],["cropped","frame_size"],["reject","decoder"]]) {
    await assert.rejects(fixture(t,mode).decodeToTarget(frames,size,signal), {message:reason});
  }
  const target = await fixture(t,"pass").decodeToTarget(frames,size,signal);
  target.close();
});

test("cancelling wakes both a full decode queue and a pending flush", async t => {
  for (const sequence of [frames, Array(10).fill(key)]) {
    const controller = new AbortController();
    const work = fixture(t,"stall").decodeToTarget(sequence,size,controller.signal);
    controller.abort();
    await assert.rejects(work, {message:"cancelled"});
  }
});

test("no pixel output when over budget, alpha is misaligned or the browser lacks codecs", async t => {
  const signal = new AbortController().signal;
  for (const [mode, reason] of [["long","limit"],["huge","limit"],["mixed","packet"],["no-codec","unsupported"]]) {
    await assert.rejects(fixture(t,mode).decodePicture(size,5,signal), {message:reason});
  }
});
