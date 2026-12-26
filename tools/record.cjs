// Optional test corpus generator. No camera, microphone, display or network input.
const { chromium } = require("playwright");
const fs = require("node:fs");
const path = require("node:path");

async function record(alpha) {
  const canvas = document.createElement("canvas");
  const voyage = Boolean(globalThis.drawVoyage);
  canvas.width = voyage ? 960 : 320;
  canvas.height = voyage ? 540 : 180;
  const ctx = canvas.getContext("2d", { alpha });
  const stream = canvas.captureStream(15);
  const recorder = new MediaRecorder(stream, {
    mimeType: "video/webm;codecs=vp8",
    videoKeyFrameIntervalDuration: 800,
    videoBitsPerSecond: voyage ? 2000000 : 200000,
  });
  const chunks = [];
  recorder.ondataavailable = event => chunks.push(event.data);
  const stopped = new Promise((resolve, reject) => {
    recorder.onstop = resolve;
    recorder.onerror = event => reject(event.error);
  });
  recorder.start(voyage ? 480 : 220);
  for (let i = 0; i < (voyage ? 110 : 70); i++) {
    if (voyage) {
      globalThis.drawVoyage(ctx, i);
    } else {
      ctx.clearRect(0, 0, 320, 180);
      ctx.fillStyle = alpha ? "rgba(20,39,44,0.35)" : "#14272c";
      ctx.fillRect(0, 0, 320, 180);
      ctx.fillStyle = "#fc7";
      ctx.fillRect((i * 5) % 320, 50, 22, 35);
      ctx.font = "bold 24px sans-serif";
      ctx.fillText("FRAME " + i, 20, 150);
    }
    await new Promise(resolve => setTimeout(resolve, 68));
  }
  recorder.stop();
  await stopped;
  stream.getTracks().forEach(track => track.stop());
  return Promise.all(chunks.map(async b => Array.from(new Uint8Array(await b.arrayBuffer()))));
}

async function main() {
  const dir = process.argv[2];
  if (!dir || fs.existsSync(dir)) throw new Error("Provide a new directory for the capture");
  const browser = await chromium.launch({ channel: process.env.CHROME_CHANNEL || "chrome" });
  try {
    const page = await browser.newPage();
    if (process.argv[3] === "--voyage") await page.evaluate(require("./voyage.cjs"));
    const chunks = await page.evaluate(record, process.argv[3] === "--alpha");
    const capture = {
      mime: "video/webm;codecs=vp8", sequence_base: 0, expected_count: chunks.length,
      directory: "chunks", pattern: "NNN.bin",
    };
    fs.mkdirSync(dir);
    fs.mkdirSync(path.join(dir, capture.directory));
    for (const [i, chunk] of chunks.entries()) {
      const file = path.join(dir, capture.directory, String(i).padStart(3, "0") + ".bin");
      fs.writeFileSync(file, Buffer.from(chunk), { flag: "wx" });
    }
    fs.writeFileSync(path.join(dir, "capture.json"), JSON.stringify(capture, null, 2) + "\n",
      { flag: "wx" });
    console.log("Chrome", browser.version(), "chunk sizes", chunks.map(c => c.length));
  } finally {
    await browser.close();
  }
}

main().catch(err => { console.error(err); process.exitCode = 1; });
