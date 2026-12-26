// Bundle only checked-in synthetic inputs. Do not scan the working directory.
import { readFileSync, mkdirSync, writeFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { join, resolve } from "node:path";
import { homedir } from "node:os";

const root = resolve(import.meta.dirname, "..");
const text = file => readFileSync(resolve(root, file), "utf8");
const encoded = file => readFileSync(resolve(root, file), "base64");
const core = join(process.env.MOON_HOME || join(homedir(), ".moon"), "lib/core");
const escape = s => s.replaceAll("&", "&amp;").replaceAll("<", "&lt;");
const licenses = [text("LICENSE"), text(join(core, "LICENSE")), text(join(core, "NOTICE"))];
execFileSync("moon", ["build", "web", "--target", "js", "--release"], { cwd: root, stdio: "inherit" });
const worker = [text("_build/js/release/build/web/web.js"), text("web/decode.js"), text("web/worker.js")].join("\n");
const chunks = {};
for (const name of ["voyage", "av", "alpha"]) {
  const root = "fixtures/chrome/" + name + "/";
  const sample = JSON.parse(text(root + "capture.json"));
  chunks[name] = Array.from({ length: sample.expected_count }, (_, i) =>
    encoded(root + "chunks/" + String(i).padStart(3, "0") + ".bin"));
}
const content = {
  STYLE: text("web/style.css"),
  APP: text("web/app.js"),
  LICENSE: escape(licenses.join("\n\n")),
  WORKER: Buffer.from(worker).toString("base64"),
  CHUNKS: JSON.stringify(chunks),
};
const html = text("web/index.html").replace(/<!--([A-Z]+)-->/g, (_, key) => {
  if (!Object.hasOwn(content, key)) throw new Error("Unknown placeholder " + key);
  return content[key];
});
mkdirSync(join(root, "_build"), { recursive: true });
const out = join(root, "_build/webmrescue.html");
writeFileSync(out, html);
console.log("Offline demo", out, Buffer.byteLength(html), "bytes");
