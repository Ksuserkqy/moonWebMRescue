// Deterministic coverage of browser-specific clocks and missing capabilities.
// Actual codec input/output is checked separately in offline.test.cjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const source = readFileSync(new URL("../web/decode.js", import.meta.url), "utf8");
const report = {
  video:{width:320, height:240}, audio:{sample_rate:48000, channels:2},
  segments:[{frames:1, clusters:[], audio:{start_ms:100, packets:3}}],
};
const bytes = Uint8Array.of(1);

function mockBrowser(t, settings = {}) {
  let at, packets, open = 0, frames = 0;
  class Decoder {
    static async isConfigSupported() { return {supported:true}; }
    constructor({ output }) { this.output = output; open++; }
    configure({ codec }) { this.audio = codec === "opus"; }
    decode(chunk) {
      const timestamp = this.audio && settings.audioTime ?
        settings.audioTime.shift() : chunk.timestamp;
      const shape = this.audio ? {numberOfChannels:2, sampleRate:48000,
        numberOfFrames:settings.samples || 2880} : {displayWidth:320, displayHeight:240};
      frames++;
      this.output({timestamp, ...shape, close:() => frames--});
    }
    async flush() {}
    close() { open--; }
  }
  class Chunk { constructor({timestamp}) { this.timestamp = timestamp; } }
  const webmRescue = {
    begin() {
      at = 0;
      packets = [["video", 90], ...(settings.pts || [100, 161, 219]).map(ms => ["audio", ms])];
      return true;
    },
    next(emit) {
      if (at >= packets.length) return false;
      emit(...packets[at++], true, bytes, 0, 1);
      return true;
    },
  };
  const check = runInNewContext(source + "\ncheckDecoding", {
    setTimeout, clearTimeout, webmRescue, EncodedVideoChunk:Chunk, EncodedAudioChunk:Chunk,
    self:{VideoDecoder: Decoder, AudioDecoder: settings.unsupported ? undefined : Decoder},
  });
  t.after(() => {
    assert.equal(open, 0, "decoder leak");
    assert.equal(frames, 0, "frame leak");
  });
  return async (input = report) => (await check(input, new AbortController().signal, () => {})).segments[0];
}

test("a segment follows either the packet timestamps or one 48 kHz sample clock", async t => {
  const direct = await mockBrowser(t)();
  assert.equal(direct.status, "passed");
  assert.equal(direct.audio_clock, "packet_pts");
  assert.equal(direct.max_audio_delta_us, 0);
  const jitter = await mockBrowser(t, {audioTime:[100000,160000,220000]})();
  assert.equal(jitter.status, "passed");
  assert.equal(jitter.audio_clock, "sample_clock");
  assert.equal(jitter.max_audio_delta_us, 1000);
  const mixed = await mockBrowser(t, {audioTime:[100000,161000,220000]})();
  assert.equal(mixed.status, "failed");
  assert.equal(mixed.reason, "timestamp");
  const size = await mockBrowser(t, {samples:2879})();
  assert.equal(size.reason, "audio_shape");
});

test("unsupported tracks, large images and excess drift are inconclusive", async t => {
  const missing = await mockBrowser(t, {unsupported:true})();
  assert.equal(missing.status, "incomplete");
  assert.equal(missing.reason, "unsupported");
  const large = await mockBrowser(t)({...report, video:{width:4097, height:1000}});
  assert.equal(large.status, "incomplete");
  assert.equal(large.reason, "limit");
  const drift = await mockBrowser(t, {pts:[100,175,245], audioTime:[100000,160000,220000]})();
  assert.equal(drift.status, "incomplete");
  assert.equal(drift.reason, "clock_drift");
  assert.equal(drift.max_audio_delta_us, 25000);
});
