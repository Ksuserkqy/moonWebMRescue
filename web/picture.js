// Decode from a genuine VP8 random access point. A media element seek may
// display a neighboring frame, so it cannot serve as the evidence here.
async function decodePicture(video, ms, signal) {
  const {width, height} = video;
  const tracks = {video: [], alpha: []};
  let bytes = 0, limit = false;
  const found = webmRescue.picture(ms, (stream, pts, key, raw, offset, size) => {
    bytes += size;
    const frames = tracks[stream];
    if (size > 16 * 1024 * 1024 || bytes > 32 * 1024 * 1024 ||
        frames.length >= 480 || width * height > 4096 * 2304 || Math.max(width, height) > 4096) {
      limit = true;
      return false;
    }
    frames.push({pts, key, data:raw.subarray(offset, offset + size)});
    return true;
  });
  if (!found) throw new Error(limit ? "limit" : "packet");
  const color = tracks.video, alpha = tracks.alpha;
  if (!color[0]?.key || color.at(-1).pts !== ms) throw new Error("packet");
  if (alpha.length && (alpha.length !== color.length ||
      alpha.some((p,i) => p.pts !== color[i].pts || p.key !== color[i].key))) {
    throw new Error("packet");
  }
  if (!self.VideoDecoder || !self.OffscreenCanvas) throw new Error("unsupported");
  const surface = new OffscreenCanvas(width, height);
  const ctx = surface.getContext("2d");
  if (!ctx) throw new Error("unsupported");
  const frame = await decodeToTarget(color, video, signal);
  try {
    ctx.drawImage(frame, 0, 0);
  } finally { frame.close(); }
  if (alpha.length) {
    // The BlockAdditional VP8 stream stores opacity in Y. Copy bytes from
    // that plane, without an RGB conversion or limited-range expansion.
    const mask = await decodeToTarget(alpha, video, signal);
    try {
      if (mask.format !== "I420") throw new Error("unsupported");
      const data = new Uint8Array(mask.allocationSize());
      const [y] = await mask.copyTo(data);
      const image = ctx.getImageData(0, 0, width, height);
      for (let row = 0; row < height; row++) {
        for (let x = 0; x < width; x++) {
          image.data[4 * (row * width + x) + 3] = data[y.offset + row * y.stride + x];
        }
      }
      ctx.putImageData(image, 0, 0);
    } finally { mask.close(); }
  }
  if (signal.aborted) throw new Error("cancelled");
  return {bitmap:surface.transferToImageBitmap(), key_ms:color[0].pts, frames:color.length};
}

// Dispose of intermediate pictures immediately. Keep the last one only
// after a flush has confirmed the exact number, order, size and times.
async function decodeToTarget(packets, {width, height}, signal) {
  let decoder, target, timer, error, wake;
  let sent = 0, seen = 0;
  function stop(reason) {
    error ||= new Error(reason);
    wake?.();
  }
  function cancel() { stop("cancelled"); }
  function check() {
    if (signal.aborted) cancel();
    if (error) throw error;
  }
  try {
    check();
    decoder = new VideoDecoder({
      output(frame) {
        if (frame.timestamp !== packets[seen]?.pts * 1000) stop("timestamp");
        if (frame.displayWidth !== width || frame.displayHeight !== height ||
            frame.visibleRect.width !== width || frame.visibleRect.height !== height) stop("frame_size");
        seen++;
        if (!error && seen === packets.length) target = frame;
        else frame.close();
        wake?.();
      },
      error() { stop("decoder"); },
    });
    signal.addEventListener("abort", cancel, {once:true});
    timer = setTimeout(() => stop("timeout"), 12000);
    decoder.configure({codec:"vp8", codedWidth:width, codedHeight:height,
      optimizeForLatency:true, hardwareAcceleration:"prefer-software"});
    for (const p of packets) {
      check();
      decoder.decode(new EncodedVideoChunk({type:p.key ? "key" : "delta",
        timestamp:p.pts * 1000, data:p.data}));
      sent++;
      check();
      if (sent - seen >= 8) {
        await new Promise(resolve => { wake = resolve; });
        wake = undefined;
      }
    }
    check();
    await Promise.race([decoder.flush(), new Promise(resolve => {
      // Output alone cannot complete the flush. Only signal errors here.
      wake = () => { if (error) resolve(); };
    })]);
    check();
    if (!target || seen !== packets.length) throw new Error("count");
    const picture = target;
    target = null;
    return picture;
  } finally {
    clearTimeout(timer);
    signal.removeEventListener("abort", cancel);
    target?.close();
    if (decoder && decoder.state !== "closed") decoder.close();
  }
}
