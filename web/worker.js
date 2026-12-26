// A single owner for each capture. Only this worker materializes media.
let chunks = [];
let report, verification;
const observed = [];

async function sha256(bytes) {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  return Array.from(digest, b => b.toString(16).padStart(2, "0")).join("");
}

// File names are scoped to the explicitly chosen directory. Inspect only its
// root manifest and the exact slots requested by the MoonBit resolver.
async function readFolder(entries) {
  const lookup = new Map(entries);
  if (lookup.size !== entries.length) return "ambiguous_directory";
  const manifest = lookup.get("capture.json");
  if (!manifest) return "missing_manifest";
  if (manifest.size > 65536) return "manifest_too_large";
  const raw = await manifest.arrayBuffer();
  let text;
  try {
    text = new TextDecoder("utf-8", {fatal: true, ignoreBOM: true}).decode(raw);
  } catch { return "invalid_utf8"; }
  const spec = JSON.parse(webmRescue.manifest(text));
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
    if (action === "trace") {
      const frame = JSON.parse(webmRescue.trace(index));
      return self.postMessage({id, trace:{requested_ms:index, frame}});
    }
    if (action === "verify") {
      verification?.abort();
      verification = new AbortController();
      const decode = await checkDecoding(report, verification.signal,
        progress => self.postMessage({id, progress}));
      return self.postMessage({ id, decode });
    }
    if (action !== "output") {
      verification?.abort();
      report = null;
    }
    if (action === "folder") {
      const error = await readFolder(data.entries);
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
    } else if (action === "output") {
      // Blob snapshots the two views. Never transfer a backing buffer: it
      // can contain discarded bytes or other segments still in use.
      const parts = [];
      const ok = webmRescue.output(index, (raw, offset, size) => {
        parts.push(raw.subarray(offset, offset + size));
      });
      if (!ok) throw new Error("Unavailable output");
      self.postMessage({ id, file: new Blob(parts, {type: "video/webm"}) });
    }
  } catch {
    self.postMessage({ id, failed: true });
  }
};
