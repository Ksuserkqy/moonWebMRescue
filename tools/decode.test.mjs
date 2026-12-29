// Deterministic coverage of browser-specific clocks and missing capabilities.
// Actual codec input/output is checked separately in offline.test.cjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const source = readFileSync(new URL("../web/decode.js", import.meta.url), "utf8");
const report = {
  video:{width:320, height:240}, audio:{sample_rate:48000, channels:2},
  segments:[{frames:1, start_ms:90, last_ms:240, clusters:[],
    audio:{start_ms:100, last_ms:219, packets:3}}],
};
const bytes = Uint8Array.of(1);

function mockBrowser(t, settings = {}) {
  let at, packets, open = 0, frames = 0;
  class Decoder {
    static async isConfigSupported() { return {supported:true}; }
    constructor({ output }) { this.output = output; open++; }
    configure({ codec, numberOfChannels }) {
      this.audio = codec === "opus";
      this.channels = numberOfChannels;
    }
    decode(chunk) {
      const timestamp = this.audio && settings.audioTime ?
        settings.audioTime.shift() : chunk.timestamp;
      const shape = this.audio ? {numberOfChannels:this.channels, sampleRate:48000,
        numberOfFrames:settings.samples || 2880} : {displayWidth:320, displayHeight:240};
      frames++;
      this.output({timestamp, ...shape, close:() => frames--,
        copyTo:this.audio ? settings.copyTo : undefined});
    }
    async flush() { settings.flush?.(); }
    close() { open--; }
  }
  class Chunk { constructor({timestamp}) { this.timestamp = timestamp; } }
  const webmRescue = {
    begin(index) {
      at = 0;
      const times = settings.segmentTimes?.(index) ?? settings.pts ?? [100, 161, 219];
      packets = [["video", 90], ...times.map(ms => ["audio", ms])];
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
  return async (input = report, onEnvelope, signal = new AbortController().signal) =>
    (await check(input, signal, () => {}, onEnvelope))?.segments[0];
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
  const rounding = await mockBrowser(t, {audioTime:[100000,160001,219999]})();
  assert.equal(rounding.status, "passed");
  assert.equal(rounding.audio_clock, "sample_clock");
  assert.equal(rounding.max_sample_error_us, 1);
  for (const end of [219998, 220002]) {
    const accumulated = await mockBrowser(t, {audioTime:[100000,160001,end]})();
    assert.equal(accumulated.reason, "timestamp");
  }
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

test("stereo peaks use original packet time, both planes and one reusable scratch buffer", async t => {
  const calls = [], buffers = new Set(), output = [];
  const check = mockBrowser(t, {
    audioTime:[100000,160000,220000],
    copyTo(pcm, {format, planeIndex}) {
      calls.push([this.timestamp, format, planeIndex]);
      buffers.add(pcm);
      pcm.fill(0);
      if (this.timestamp === 100000) {
        pcm[0] = planeIndex ? -0.75 : 0.25;
        pcm[48] = planeIndex ? 0.1 : -0.5;
      }
      if (this.timestamp === 160000 && planeIndex === 1) pcm[0] = 1.25;
      if (this.timestamp === 220000) pcm[2879] = -0.125;
    },
  });
  const result = await check(report, (index, peaks) => output.push([index, peaks]));
  assert.equal(result.status, "passed");
  assert.equal(result.audio_clock, "sample_clock");
  assert.equal(buffers.size, 1);
  assert.equal([...buffers][0].length, 2880);
  assert.deepEqual(calls, [100000,160000,220000].flatMap(ts =>
    [[ts,"f32-planar",0], [ts,"f32-planar",1]]));
  assert.equal(output.length, 1);
  const [[index, peaks]] = output;
  assert.equal(index, 0);
  assert.equal(Object.prototype.toString.call(peaks), "[object Uint8Array]");
  // [90, 279) has 10 ms without audio before the first packet at 100.
  const expected = new Uint8Array(189);
  expected[10] = 191;
  expected[11] = 128;
  expected[71] = 255; // PTS 161, even though AudioData.timestamp says 160 ms.
  expected[188] = 32;
  assert.deepEqual([...peaks], [...expected]);
  assert.equal("peaks" in result, false);
});

test("mono bins span the longer clock and preserve boundary samples after scaling", async t => {
  const pts = Array.from({length:18}, (_, i) => 100 + 60 * i);
  const first = {frames:1, start_ms:120, last_ms:1150, clusters:[],
    audio:{start_ms:100, last_ms:1120, packets:18}};
  const input = {...report, audio:{...report.audio,channels:1},
    segments:[first,{...first,last_ms:1200}]};
  const output = [];
  let calls = 0;
  const result = await mockBrowser(t, {pts, copyTo(pcm) {
    calls++;
    pcm.fill(0);
    // 1080 ms maps 50.625 samples per bucket. The second segment extends
    // to 1100 ms on video and has 51.5625 samples per bucket.
    if (this.timestamp === 100000) { pcm[50] = 0.5; pcm[51] = 1; }
    if (this.timestamp === 1120000) pcm[2879] = -1;
  }})(input, (i, peaks) => output.push([i, peaks.length, peaks[0], peaks[1], peaks[1023]]));
  assert.equal(result.status, "passed");
  assert.equal(calls, 36);
  assert.deepEqual(output, [[0,1024,128,255,255], [1,1024,255,0,0]]);
});

test("optional peaks never leak from failed, cancelled or partially copied segments", async t => {
  const unexpected = () => assert.fail("published an incomplete envelope");
  const silent = pcm => pcm.fill(0);
  const ordinary = await mockBrowser(t)();
  const missing = await mockBrowser(t)(report, unexpected);
  assert.equal(missing.status, "passed");
  let calls = 0;
  const conversion = await mockBrowser(t, {copyTo(pcm) {
    if (++calls === 2) throw new Error("unsupported");
    pcm.fill(1);
  }})(report, unexpected);
  assert.equal(calls, 2);
  assert.equal(JSON.stringify(conversion), JSON.stringify(ordinary));
  const short = {...report, segments:[{...report.segments[0],frames:2}]};
  assert.equal((await mockBrowser(t, {copyTo:silent})(short, unexpected)).reason, "count");
  const controller = new AbortController();
  const cancel = mockBrowser(t, {copyTo:silent, flush:() => controller.abort()});
  assert.equal(await cancel(report, unexpected, controller.signal), undefined);
  await mockBrowser(t, {copyTo() { calls++; }})();
  assert.equal(calls, 2, "no callback means no sample copies");
});

test("the envelope budget skips oversized segments without stopping normal decoding", async t => {
  const sizes = [5001, 5000, 5000, 5000, 3];
  const input = {...report, segments:sizes.map(packets => ({
    frames:1, start_ms:90, last_ms:100 + 59 * packets, clusters:[],
    audio:{start_ms:100, last_ms:100 + 59 * (packets - 1), packets},
  }))};
  let index;
  const attempted = [];
  const check = mockBrowser(t, {
    segmentTimes(i) {
      index = i;
      return Array.from({length:sizes[i]}, (_, n) => 100 + n * 59);
    },
    // Reserve work up front. A failed copy must not cause repeat attempts.
    copyTo() { attempted.push(index); throw new Error("unsupported"); },
  });
  const result = await check(input, () => assert.fail("no envelope was completed"));
  assert.equal(result.status, "passed");
  assert.equal(index, 4);
  assert.deepEqual(attempted, [1,2,3]);
});
