// WebCodecs runs in the capture worker. No pixels or PCM leave the worker.
// The optional display envelope is separate from the verification report.
async function checkDecoding(report, signal, progress, onEnvelope) {
  const segments = [];
  let remaining = 15000;
  for (const [i, segment] of report.segments.entries()) {
    if (signal.aborted) return null;
    progress({index:i, total:report.segments.length});
    const envelope = onEnvelope && audioEnvelope(segment, remaining);
    if (envelope) remaining -= segment.audio.packets;
    const result = await checkSegment(i, report, segment, signal, envelope);
    if (signal.aborted) return null;
    segments.push(result);
    if (result.status === "passed" && envelope?.peaks) {
      onEnvelope(i, envelope.peaks);
    }
  }
  const status = segments.length && segments.every(s => s.status === "passed") ? "passed" :
    segments.some(s => s.status === "failed") ? "failed" : "incomplete";
  return {engine:"WebCodecs", status, segments};
}

// One bucket per millisecond for short clips, at most 1024 over the whole
// timeline. Use integer sample positions, including when the browser emits
// audio on its own continuous clock instead of the original packet PTS.
function audioEnvelope(segment, remaining) {
  const audio = segment.audio;
  if (!segment.frames || !audio?.packets || audio.packets > Math.min(5000, remaining)) return;
  const origin = Math.min(segment.start_ms, audio.start_ms);
  const duration = Math.max(segment.last_ms, audio.last_ms + 60) - origin;
  if (!Number.isSafeInteger(duration) || duration <= 0 || duration > 300000) return;
  const samples = duration * 48;
  const peaks = new Uint8Array(Math.min(duration, 1024));
  const pcm = new Float32Array(2880);
  const options = {format:"f32-planar", planeIndex:0};
  return {
    peaks,
    add(frame, pts) {
      const offset = (pts / 1000 - origin) * 48;
      if (!Number.isSafeInteger(offset) || offset < 0 || offset + pcm.length > samples) {
        this.peaks = null;
        return;
      }
      for (let channel = 0; channel < frame.numberOfChannels; channel++) {
        options.planeIndex = channel;
        try {
          frame.copyTo(pcm, options);
        } catch {
          // An unsupported plane conversion must not invalidate a decode.
          this.peaks = null;
          return;
        }
        let bin = Math.floor(offset * peaks.length / samples);
        let i = 0;
        while (i < pcm.length) {
          const stop = Math.min(pcm.length, Math.ceil((bin + 1) * samples / peaks.length) - offset);
          let max = 0;
          while (i < stop) {
            const amplitude = Math.abs(pcm[i++]);
            if (amplitude > max) max = amplitude;
          }
          peaks[bin] = Math.max(peaks[bin], Math.round(Math.min(max, 1) * 255));
          bin++;
        }
      }
    },
  };
}

async function checkSegment(index, report, segment, signal, envelope) {
  const video = report.video;
  const audio = report.audio;
  const expected = {
    video: segment.frames,
    alpha: segment.clusters.reduce((n, c) => n + (c.alpha ? c.frames : 0), 0),
    audio: segment.audio?.packets || 0,
  };
  const counts = {video:0, alpha:0, audio:0};
  const tracks = new Map();
  let outstanding = 0, failure, notify;
  let packetClock = true, sampleClock = true, maxAudioDeltaUs = 0, sampleErrorUs = 0;
  function fail(reason) {
    failure ||= reason;
    notify?.();
  }
  function check() {
    if (signal.aborted) throw new Error("cancelled");
    if (failure) throw new Error(failure);
  }
  // Keep a bounded queue. Flushing between batches would require another
  // key frame and would lose dependencies on earlier pictures.
  async function waitFor(promise) {
    let timer, cancel;
    try {
      return await Promise.race([promise, new Promise((_, reject) => {
        cancel = () => reject(new Error("cancelled"));
        signal.addEventListener("abort", cancel, {once:true});
        timer = setTimeout(() => reject(new Error("timeout")), 12000);
      })]);
    } finally {
      clearTimeout(timer);
      signal.removeEventListener("abort", cancel);
    }
  }
  function output(kind, timestamps, frame) {
    try {
      const pts = timestamps.shift();
      if (pts === undefined) fail("count");
      if (kind === "audio") {
        // Some Opus decoders timestamp PCM on a continuous 48 kHz sample
        // clock. Require one consistent model over the entire segment.
        const clock = segment.audio.start_ms * 1000 + counts.audio * 60000;
        packetClock &&= frame.timestamp === pts;
        // Chrome can truncate the continuous sample clock by 1 µs
        // (e.g. 4,797,999 instead of 4,798,000). Compare to the absolute
        // origin every time so this allowance can never accumulate.
        sampleErrorUs = Math.max(sampleErrorUs, Math.abs(frame.timestamp - clock));
        sampleClock &&= sampleErrorUs <= 1;
        maxAudioDeltaUs = Math.max(maxAudioDeltaUs, Math.abs(frame.timestamp - pts));
        if (!packetClock && !sampleClock) fail("timestamp");
        if (maxAudioDeltaUs > 20000) fail("clock_drift");
        if (frame.numberOfChannels !== audio.channels || frame.sampleRate !== audio.sample_rate ||
            frame.numberOfFrames !== 2880) fail("audio_shape");
        if (!failure && envelope?.peaks && counts.audio < expected.audio && !signal.aborted) {
          envelope.add(frame, pts);
        }
      } else if (frame.timestamp !== pts) {
        fail("timestamp");
      } else if (frame.displayWidth !== video.width || frame.displayHeight !== video.height) {
        fail("frame_size");
      }
      counts[kind]++;
      outstanding--;
    } finally {
      frame.close();
      notify?.();
    }
  }
  function feed(kind, ms, key, raw, offset, size) {
    const track = tracks.get(kind);
    if (!track || !size || offset < 0 || offset + size > raw.length) throw new Error("packet");
    if (size > 16 * 1024 * 1024) throw new Error("limit");
    const timestamp = ms * 1000;
    const Chunk = kind === "audio" ? EncodedAudioChunk : EncodedVideoChunk;
    const data = new Chunk({type: key ? "key" : "delta", timestamp, data: raw.subarray(offset, offset + size)});
    track.timestamps.push(timestamp);
    outstanding++;
    track.decoder.decode(data);
  }
  try {
    if (Math.max(video.width, video.height) > 4096 || video.width * video.height > 4096 * 2304) {
      throw new Error("limit");
    }
    for (const [kind, n] of Object.entries(expected)) {
      if (!n) continue;
      const Decoder = kind === "audio" ? self.AudioDecoder : self.VideoDecoder;
      const config = kind === "audio" ?
        {codec:"opus", sampleRate:audio.sample_rate, numberOfChannels:audio.channels} :
        {codec:"vp8", codedWidth:video.width, codedHeight:video.height,
         optimizeForLatency:true, hardwareAcceleration:"prefer-software"};
      if (!Decoder || !(await waitFor(Decoder.isConfigSupported(config))).supported) throw new Error("unsupported");
      check();
      const timestamps = [];
      const decoder = new Decoder({
        output: frame => output(kind, timestamps, frame),
        error: () => fail("decoder"),
      });
      tracks.set(kind, {timestamps, decoder});
      decoder.configure(config);
    }
    check();
    if (!webmRescue.begin(index)) throw new Error("packet");
    while (webmRescue.next(feed)) {
      if (outstanding >= 16) {
        await waitFor(new Promise(resolve => { notify = resolve; }));
        notify = null;
      }
      check();
    }
    await waitFor(Promise.all([...tracks.values()].map(t => t.decoder.flush())));
    check();
    if (outstanding || Object.keys(counts).some(k => counts[k] !== expected[k])) throw new Error("count");
    const timing = expected.audio ? {
      audio_clock: packetClock ? "packet_pts" : "sample_clock",
      max_audio_delta_us: maxAudioDeltaUs,
      ...(!packetClock ? {max_sample_error_us: sampleErrorUs} : {}),
    } : {};
    return {status:"passed", ...counts, ...timing};
  } catch (error) {
    const code = failure || error.message;
    const skipped = ["unsupported", "limit", "timeout", "cancelled", "clock_drift"].includes(code);
    const reason = skipped || ["timestamp","audio_shape","frame_size","count","packet"].includes(code) ?
      code : "decoder";
    const timing = reason === "clock_drift" ? {max_audio_delta_us:maxAudioDeltaUs} : {};
    return {status:skipped ? "incomplete" : "failed", reason, ...counts, ...timing};
  } finally {
    for (const {decoder} of tracks.values()) if (decoder.state !== "closed") decoder.close();
  }
}
