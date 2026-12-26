// The browser and CLI must agree even when the file is opened without a server.
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { pathToFileURL } = require("node:url");
const { test } = require("node:test");
const { chromium } = require("playwright-core");

const root = path.resolve(__dirname, "..");
const url = pathToFileURL(path.join(root, "_build/webmrescue.html")).href;
const cli = path.join(root, "_build/js/release/build/webmrescue.js");
const input = path.join(root, "fixtures/chrome/voyage");

async function open(browser, width, height) {
  const page = await browser.newPage({ viewport: { width, height }, offline: true });
  const faults = [];
  page.on("pageerror", e => { console.error(e); faults.push(e.message); });
  page.on("console", message => { if (message.type() === "warning") console.log(message.text()); });
  page.on("request", r => { if (/^https?:/.test(r.url())) faults.push(r.url()); });
  page.setDefaultTimeout(6500);
  await page.goto(url);
  await page.waitForFunction(() => document.querySelector("video").readyState >= 2);
  assert.deepEqual(faults, []);
  return { page, faults };
}

async function download(page, selector) {
  // Space real downloads so the test does not exhaust the browser’s download rate limit.
  await new Promise(resolve => setTimeout(resolve, 320));
  const [file] = await Promise.all([page.waitForEvent("download"), selector.click()]);
  return fs.readFileSync(await file.path());
}

async function readReport(page) {
  await page.locator("#report").click();
  const summary = JSON.parse(await download(page, page.locator("#save")));
  await page.keyboard.press("Escape");
  return summary.report;
}

test("offline previews, downloads and all simulated losses match the CLI", async t => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "webmrescue-ui-"));
  t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
  const browser = await chromium.launch({ channel: process.env.CHROME_CHANNEL || "chrome" });
  t.after(() => browser.close());
  const { page, faults } = await open(browser, 1280, 720);
  assert.ok((await page.locator("#slots").boundingBox()).y < 680);
  assert.equal(await page.locator(".segment").count(), 2);
  await page.locator("#overlay").click();
  await page.waitForFunction(() => document.querySelector("video").currentTime > .1);
  await page.locator("#playback").click();
  await page.locator("#advance").click();
  await page.waitForFunction(() => document.querySelector("video").currentTime > 4.2);
  await page.locator("#playback").click();
  await page.locator("#seek").press("Home");
  await page.waitForFunction(() => document.getElementById("clock").textContent === "00:04.188");
  await page.locator("#guide").click();
  await page.locator("#dismiss").click();
  await page.locator("#licenses").click();
  assert.match(await page.locator("#details").textContent(), /MIT License/);
  await page.keyboard.press("Escape");

  const count = await page.locator("#slots button").count();
  assert.equal(count, 16);
  for (const prefix of [false, true]) {
    if (prefix) {
      await page.locator("#slots button").nth(7).click();
      await page.locator("#prefix").check();
    }
    for (const missing of [7, -1, ...Array.from({length: count}, (_, i) => i).filter(i => i !== 7)]) {
      if (missing === -1) await page.locator("#reset").click();
      else if (missing !== 7) await page.locator("#slots button").nth(missing).click();
      console.log(prefix ? "Prefix" : "Complete", missing);
      const work = path.join(tmp, (prefix ? "plus-" : "") + missing);
      const omit = String(missing).padStart(3, "0") + ".bin";
      fs.cpSync(input, work, { recursive: true, filter: p => path.basename(p) !== omit });
      const run = spawnSync(process.execPath, [cli, "--manifest", "capture.json", "--json",
        "--export", "--out-dir", "out", ...(prefix ? ["--keep-prefix"] : [])], { cwd: work, encoding: "utf8" });
      assert.equal(run.status, missing === 0 ? 3 : 0, run.stderr);
      const { report } = JSON.parse(run.stdout);
      assert.deepEqual(await readReport(page), report);
      if (prefix && missing === 8) {
        assert.match(await page.locator("#summary").textContent(), /94 帧/);
        assert.equal(await page.locator("#benefit").textContent(), "多保留 8 帧");
        await page.locator("#report").click();
        assert.match(await page.locator("#details td").allTextContents().then(a => a.join()), /前缀/);
        await page.keyboard.press("Escape");
      }
      if (missing === 0) assert.equal(await page.locator(".segment").count(), 0);
      for (let i = 0; i < report.segments.length; i++) {
        const video = await download(page, page.locator(".segment .plain").nth(i));
        const file = path.join(work, "out", "recovered-" + (i+1) + ".webm");
        assert.ok(video.equals(fs.readFileSync(file)), "output bytes differ");
      }
    }
  }
  await page.setInputFiles("#fileInput", path.join(tmp, "7/out/recovered-2.webm"));
  const single = await readReport(page);
  assert.equal(single.keep_prefix, false);
  await page.locator("#prefix").check();
  assert.deepEqual(await readReport(page), { ...single, keep_prefix: true });
  assert.equal(await page.locator("#name").textContent(), "recovered-2.webm");
  assert.ok(await page.locator("#simulation").isHidden());
  assert.equal(single.segments.length, 1);
  assert.equal(single.segments[0].start_ms, 4188);
  await page.setInputFiles("#fileInput", { name: "bad.webm", mimeType: "video/webm", buffer: Buffer.of(0) });
  assert.equal((await readReport(page)).error, "invalid_ebml");
  await page.locator("#sample").click();
  await page.waitForSelector(".segment");
  assert.deepEqual(faults, []);
  await page.close();

  for (const [width, height] of [[1366, 860], [820, 1000], [800, 900], [940, 800], [390, 844], [320, 660]]) {
    const {page: screen, faults: errors} = await open(browser, width, height);
    assert.ok(await screen.evaluate(() => document.body.scrollWidth <= innerWidth));
    assert.ok(await screen.evaluate(() => {
      const segments = document.getElementById("segments");
      const scale = document.getElementById("scale").getBoundingClientRect();
      const labels = [...document.querySelectorAll("#scale span")];
      return segments.scrollHeight <= segments.clientHeight + 1 &&
        labels.slice(1,-1).every((element, i) => {
          const box = element.getBoundingClientRect();
          const mark = scale.x + (i+1) * scale.width / (labels.length - 1);
          return Math.abs(box.x + box.width / 2 - mark) < 1;
        });
    }), "timeline or results layout at " + width);
    if (process.env.CAPTURE_DIR) {
      await screen.screenshot({path:path.join(process.env.CAPTURE_DIR, width + ".png"), fullPage:true});
    }
    await screen.locator("#slots button").nth(8).click();
    await screen.waitForSelector(".segment");
    assert.match(await screen.locator("#summary").textContent(), /86/);
    assert.deepEqual(errors, []);
    await screen.close();
  }
});
