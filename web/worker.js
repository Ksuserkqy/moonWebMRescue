// A single owner for each capture. Only this worker materializes media.
let chunks = [];
let base = 0;
self.onmessage = ({ data }) => {
  const { id, action, index } = data;
  try {
    if (action === "load") {
      chunks = data.chunks;
      base = data.base;
    }
    if (action === "load" || action === "simulate") {
      const parts = chunks.map((bytes, i) => i === index ? new Uint8Array() : bytes);
      const report = JSON.parse(webmRescue.inspect(parts, base, data.keepPrefix));
      self.postMessage({ id, report });
    } else if (action === "output") {
      const bytes = webmRescue.materialize(index);
      if (!bytes.length) throw new Error("Unavailable output");
      self.postMessage({ id, bytes }, [bytes.buffer]);
    }
  } catch {
    self.postMessage({ id, failed: true });
  }
};
