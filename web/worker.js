// A single owner for each capture. Only this worker materializes media.
let chunks = [];
let report, verification;
const observed = [];
const pictures = new Map();

function cancelPictures() {
  for (const job of pictures.values()) job.abort();
  pictures.clear();
}

async function sha256(bytes) {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  return Array.from(digest, b => b.toString(16).padStart(2, "0")).join("");
}

async function readManifest(manifest) {
  if (manifest.size > 65536) return {error: "manifest_too_large"};
  const raw = await manifest.arrayBuffer();
  let text;
  try {
    text = new TextDecoder("utf-8", {fatal: true, ignoreBOM: true}).decode(raw);
  } catch { return {error: "invalid_utf8"}; }
  return JSON.parse(webmRescue.manifest(text));
}

// Read only slots resolved by MoonBit. An actual manifest always wins.
// With no manifest, require a second request carrying confirmed endpoints.
async function readFolder(entries, bounds) {
  const lookup = new Map(entries);
  if (lookup.size !== entries.length) return "ambiguous_directory";
  const manifest = lookup.get("capture.json");
  if (!manifest && !bounds) return "missing_manifest";
  const spec = manifest ? await readManifest(manifest) :
    JSON.parse(webmRescue.numbered([...lookup.keys()].filter(name => !name.includes("/")),
      bounds.first, bounds.last));
  if (spec.error) return spec.error;
  const path = spec.directory === "." ? "" : spec.directory + "/";
  if (path && !entries.some(([name]) => name.startsWith(path))) return "invalid_directory";
  const files = spec.names.map(name => lookup.get(path + name));
  if (files.reduce((n, f) => n + (f?.size || 0), 0) > 268435456) return "input_too_large";
  if (spec.checksums && !globalThis.crypto?.subtle) return "sha256_unavailable";
  const parts = [];
  for (const f of files) {
    const data = f?.size ? new Uint8Array(await f.arrayBuffer()) : new Uint8Array();
    if (spec.checksums) observed.push(data.length ? await sha256(data) : "");
    parts.push(data);
  }
  chunks = parts;
}

self.onmessage = async ({ data }) => {
  const { id, action, index } = data;
  try {
    if (action === "survey") {
      const info = JSON.parse(webmRescue.numbered(data.names, -1, -1));
      return self.postMessage({id, ...info});
    }
    if (action === "profile") {
      const result = JSON.parse(webmRescue.profile(chunks, observed));
      return self.postMessage({id, ...result});
    }
    if (action === "trace") {
      const frame = JSON.parse(webmRescue.trace(index));
      return self.postMessage({id, trace:{requested_ms:index, frame}});
    }
    if (action === "closePictures") {
      cancelPictures();
      return self.postMessage({id});
    }
    if (action === "picture") {
      const side = data.side;
      pictures.get(side)?.abort();
      const job = new AbortController();
      pictures.set(side, job);
      const window = JSON.parse(webmRescue.neighbors(index));
      try {
        if (!window?.exact) throw new Error("packet");
        const result = await decodePicture(report.video, index, job.signal);
        return self.postMessage({id, window, ...result}, [result.bitmap]);
      } catch (error) {
        return self.postMessage({id, window, reason:error.message});
      } finally {
        if (pictures.get(side) === job) pictures.delete(side);
      }
    }
    if (action === "verify") {
      verification?.abort();
      verification = new AbortController();
      const decode = await checkDecoding(report, verification.signal,
        progress => self.postMessage({id, progress}));
      return self.postMessage({ id, decode });
    }
    if (action === "output" || action === "archive") {
      // Blob snapshots only the validated ranges. A backing buffer can
      // contain discarded bytes or other segments that are still in use.
      const parts = [];
      const emit = (raw, offset, size) => parts.push(raw.subarray(offset, offset + size));
      const zip = action === "archive";
      const ok = zip ? webmRescue.archive(new TextEncoder().encode(data.summary), emit) :
        webmRescue.output(index, emit);
      if (!ok) throw new Error("Unavailable output");
      const type = zip ? "application/zip" : "video/webm";
      return self.postMessage({ id, file: new Blob(parts, {type}) });
    }
    verification?.abort();
    cancelPictures();
    report = null;
    if (action === "folder") {
      const error = await readFolder(data.entries, data.bounds);
      if (error) return self.postMessage({ id, error });
    } else if (action === "load") {
      chunks = data.chunks;
    }
    if (action === "folder" || action === "load" || action === "simulate") {
      const missing = new Set(data.missing);
      const parts = chunks.map((bytes, i) => missing.has(i) ? new Uint8Array() : bytes);
      const result = JSON.parse(webmRescue.inspect(parts, data.keepPrefix, observed));
      report = result.report;
      self.postMessage({ id, ...result });
    }
  } catch {
    self.postMessage({ id, failed: true });
  }
};
