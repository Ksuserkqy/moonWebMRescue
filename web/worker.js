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
  if (path && !spec.checksums && !entries.some(([name]) => name.startsWith(path))) return "invalid_directory";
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

// Digest selected files without touching the current Recovery, decoder or
// archive. A new analysis invalidates staging even during an async read.
let staged, revision = 0;
async function stageBackups({id, files, catalog, missing}) {
  if (!globalThis.crypto?.subtle) return {error:"sha256_unavailable"};
  const token = ++revision;
  const copies = [], candidates = [];
  const actual = observed.slice();
  if (catalog) {
    // Fixed, deliberately unordered synthetic cache. One wrong byte in
    // the first copy of 07; only actual files 03, 00 and 07 are available.
    const damaged = chunks[7].slice();
    damaged[damaged.length >> 1] ^= 1;
    copies.push(damaged, chunks[3], chunks[0], chunks[7]);
    const holes = new Set(missing);
    for (const [i, part] of chunks.entries()) {
      if (token !== revision) return {};
      actual.push(holes.has(i) ? "" : await sha256(part));
    }
  } else {
    if (!observed.length) return {error:"sha256_required"};
    if (files.length + chunks.length > 65536) return {error:"backup_limit"};
    const size = chunks.reduce((n, chunk) => n + chunk.length, 0);
    if (files.reduce((n, f) => n + f.size, size) > 268435456) return {error:"input_too_large"};
    for (const file of files) {
      if (token !== revision) return {};
      copies.push(new Uint8Array(await file.arrayBuffer()));
    }
  }
  for (const bytes of copies) {
    if (token !== revision) return {};
    candidates.push(bytes.length ? await sha256(bytes) : "");
  }
  if (token !== revision) return {};
  staged = {id, copies, actual, candidates, catalog};
  return {ready:id};
}

self.onmessage = async ({ data }) => {
  const { id, action, index } = data;
  try {
    if (action === "stageBackups") {
      const result = await stageBackups(data);
      return self.postMessage({id, ...result});
    }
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
      const envelopes = [];
      const decode = await checkDecoding(report, verification.signal,
        progress => self.postMessage({id, progress}),
        (index, peaks) => { envelopes[index] = peaks; });
      return self.postMessage({ id, decode, envelopes });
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
    revision++;
    if (!data.backupId || staged?.id !== data.backupId) staged = null;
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
      // Keep the ordinary result if the expanded input exceeds its budget.
      // MoonBit commits a new export cursor only after successful matching.
      if (staged && result.report) {
        const {actual, copies, candidates, catalog} = staged;
        const repaired = JSON.parse(webmRescue.repair(
          parts, data.keepPrefix, actual, copies, candidates, catalog));
        if (repaired.error) {
          result.backupError = repaired.error;
          staged = null;
        } else {
          result.before = result.report.segments.reduce((n, s) => n + s.frames, 0);
          // Jump only to a known gap boundary that now has an exact frame.
          // A gap with unknown bounds gives us no reliable seek target.
          if (repaired.backup.fills.length) {
            const gap = result.report.gaps.find(g => g.start_ms != null &&
              g.resume_ms != null && g.start_ms < g.resume_ms);
            if (gap) result.recoveredFrame = JSON.parse(webmRescue.neighbors(gap.start_ms)).exact;
          }
          Object.assign(result, repaired);
        }
      }
      report = result.report;
      self.postMessage({ id, ...result });
    }
  } catch {
    self.postMessage({ id, failed: true });
  }
};
