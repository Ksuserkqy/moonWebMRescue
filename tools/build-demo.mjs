// Bundle only explicitly listed inputs. No working-tree or directory globbing.
import { lstatSync, readFileSync, mkdirSync, writeFileSync, readdirSync } from "node:fs";
import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { join, resolve } from "node:path";
import { homedir } from "node:os";

const pages = process.argv[2] === "--pages";
if (process.argv.length !== (pages ? 3 : 2)) throw new Error("Usage: node tools/build-demo.mjs [--pages]");
const root = resolve(import.meta.dirname, "..");
const text = file => readFileSync(resolve(root, file), "utf8");
const encoded = file => readFileSync(resolve(root, file), "base64");
const core = join(process.env.MOON_HOME || join(homedir(), ".moon"), "lib/core");
const escape = s => s.replaceAll("&", "&amp;").replaceAll("<", "&lt;");
const licenses = [text("LICENSE"), text(join(core, "LICENSE")), text(join(core, "NOTICE"))];
execFileSync("moon", ["build", "web", "--target", "js", "--release"], { cwd: root, stdio: "inherit" });
const worker = [text("_build/js/release/build/web/web.js"), text("web/picture.js"), text("web/decode.js"), text("web/worker.js")].join("\n");
const samples = [
  ["voyage", "湖上帆影", "单轨示例"],
  ["av", "音画同步", "双轨示例"],
  ["late", "音频晚到", "晚到示例"],
  ["alpha", "透明画布", "透明示例"],
];
const options = [];
const chunks = {}, catalogs = {};
for (const [name, title, label] of samples) {
  if (pages && !["voyage", "late"].includes(name)) continue;
  const folder = name === "late" ? "examples/late-audio/" : "fixtures/chrome/" + name + "/";
  const sample = JSON.parse(text(folder + "capture.json"));
  chunks[name] = Array.from({ length: sample.expected_count }, (_, i) =>
    encoded(folder + "chunks/" + String(i).padStart(3, "0") + ".bin"));
  // The byte cuts in audio_lab.js belong only to this synthetic recording.
  if (name === "late") {
    const hash = createHash("sha256");
    for (const data of chunks[name]) hash.update(data, "base64");
    if (hash.digest("hex") !== "1accaf4f4d9a415ecb00bbb71d0cf868c875dffd9cf8e07148ad0561426b6943") {
      throw new Error("Recheck the audio gap scenarios against the updated recording");
    }
  }
  // Save expected digests before any loss or corruption is simulated.
  catalogs[name] = {mime:sample.mime, sequence_base:0, directory:"chunks", pattern:"NNN.bin",
    expected_count:chunks[name].length,
    sha256:chunks[name].map(data => createHash("sha256").update(data, "base64").digest("hex"))};
  options.push('<option value="' + name + '" data-title="' + title + '">' + label + '</option>');
}
const app = [text("web/app.js"), text("web/audio.js"), text("web/audio_lab.js"), text("web/edges.js")].join("\n").replace(/\r\n?/g, "\n");
const content = {
  STYLE: text("web/style.css"),
  APP: app,
  HASH: createHash("sha256").update(app).digest("base64"),
  EDITION: pages ? "pages" : "full",
  OPTIONS: options.join(""),
  LICENSE: escape(licenses.join("\n\n")),
  WORKER: Buffer.from(worker).toString("base64"),
  CHUNKS: JSON.stringify(chunks),
  CATALOGS: JSON.stringify(catalogs),
};
const html = text("web/index.html").replace(/<!--([A-Z]+)-->/g, (_, key) => {
  if (!Object.hasOwn(content, key)) throw new Error("Unknown placeholder " + key);
  return content[key];
});
const dir = join(root, pages ? "_build/pages" : "_build");
mkdirSync(dir, { recursive: true });
const out = join(dir, pages ? "index.html" : "webmrescue.html");
// A Pages artifact must contain precisely one generated document.
if (pages && (!lstatSync(dir).isDirectory() || readdirSync(dir).some(name =>
    name !== "index.html" || !lstatSync(out).isFile() || lstatSync(out).nlink !== 1))) {
  throw new Error("Unexpected file in Pages staging directory");
}
writeFileSync(out, html);
console.log(pages ? "Pages demo" : "Offline demo", out, Buffer.byteLength(html), "bytes");
