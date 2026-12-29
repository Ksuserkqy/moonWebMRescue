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

async function open(browser, width, height, fragment = "") {
  const page = await browser.newPage({ viewport: { width, height }, offline: true });
  const faults = [];
  page.on("pageerror", e => { console.error(e); faults.push(e.message); });
  page.on("console", message => { if (message.type() === "warning") console.log(message.text()); });
  page.on("request", r => { if (/^https?:/.test(r.url())) faults.push(r.url()); });
  page.setDefaultTimeout(6500);
  await page.goto(url + fragment);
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

async function readSummary(page) {
  await page.locator("#report").click();
  const summary = JSON.parse(await download(page, page.locator("#save")));
  await page.keyboard.press("Escape");
  assert.equal(summary.validation, summary.report.integrity ? "structure_and_checksums" : "structure_only");
  return summary;
}

async function readReport(page) {
  return (await readSummary(page)).report;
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
  await page.locator("#import").click();
  const [singlePicker] = await Promise.all([page.waitForEvent("filechooser"),
    page.getByRole("button", { name: "选择 WebM 文件" }).click()]);
  await singlePicker.setFiles(path.join(tmp, "7/out/recovered-2.webm"));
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

test("folder imports respect manifest paths, numbering, gaps and invalid inputs", async t => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "webmrescue-folder-"));
  t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
  const browser = await chromium.launch({ channel: process.env.CHROME_CHANNEL || "chrome" });
  t.after(() => browser.close());
  const {page, faults} = await open(browser, 820, 900);
  await page.setViewportSize({width: 390, height: 844});
  const capture = path.join(tmp, "capture.json");
  const options = {mime: "video/webm", sequence_base: 98, expected_count: 5,
    directory: "parts", pattern: "clip-NN.bin"};
  const write = data => fs.writeFileSync(capture, JSON.stringify(data));
  fs.mkdirSync(path.join(tmp, "parts"));
  for (const i of [0, 1, 3, 4]) {
    fs.copyFileSync(path.join(root, "fixtures/chunks", "00" + i + ".bin"),
      path.join(tmp, "parts", "clip-" + (98 + i) + ".bin"));
  }
  // A matching basename outside the requested directory cannot fill a hole.
  fs.writeFileSync(path.join(tmp, "clip-100.bin"), "decoy");
  await page.locator("#import").click();
  assert.ok(await page.locator("#dialog").evaluate(d => d.scrollWidth <= d.clientWidth));
  if (process.env.CAPTURE_DIR) {
    await page.screenshot({path: path.join(process.env.CAPTURE_DIR, "folder.png")});
  }
  // Linux Chrome blocks native file selection below a 400px window width.
  // Keep the narrow layout assertion, then exercise the picker at desktop size.
  await page.setViewportSize({width: 820, height: 900});
  const [picker] = await Promise.all([page.waitForEvent("filechooser"),
    page.getByRole("button", { name:"选择分片文件夹" }).click()]);
  await picker.setFiles(tmp);
  await page.getByText(/根目录含 capture.json/).waitFor();
  assert.ok(await page.locator("#report").isDisabled());
  assert.equal(await page.locator(".segment").count(), 0);

  write({ ...options, directory: ".." });
  await page.setInputFiles("#folderInput", tmp);
  await page.locator("#notice").filter({hasText:"直接子目录"}).waitFor();
  fs.writeFileSync(capture, Buffer.from([0xfe, 0xff]));
  await page.setInputFiles("#folderInput", tmp);
  await page.locator("#notice").filter({hasText:"UTF-8"}).waitFor();
  write(options);
  await page.setInputFiles("#folderInput", tmp);
  const actual = await readReport(page);
  assert.deepEqual(actual.missing, [100]);
  assert.deepEqual(actual.segments.map(s => s.frames), [10, 10]);
  assert.equal(actual.segments[1].source.first_chunk, 101);
  assert.equal(await page.locator("#kind").textContent(), "分片目录");
  assert.ok(await page.locator("#simulation").isHidden());
  assert.ok(!JSON.stringify(actual).includes(path.basename(tmp)));
  const run = spawnSync(process.execPath, [cli, "--manifest", "capture.json", "--json", "--export"],
    {cwd: tmp, encoding: "utf8"});
  assert.equal(run.status, 0);
  assert.deepEqual(actual, JSON.parse(run.stdout).report);
  for (let i = 0; i < 2; i++) {
    const file = await download(page, page.locator(".segment .plain").nth(i));
    assert.ok(file.equals(fs.readFileSync(path.join(tmp, "recovered-" + (i + 1) + ".webm"))));
  }

  // Keep the folder when switching strategy, then accept a manifest pointing at ".".
  await page.locator("#prefix").check();
  assert.deepEqual(await readReport(page), {...actual, keep_prefix:true});
  fs.writeFileSync(path.join(tmp, "record-1.webm"), "");
  fs.copyFileSync(path.join(tmp, "recovered-2.webm"), path.join(tmp, "record-0.webm"));
  write({ ...options, directory: ".", sequence_base: 0, expected_count: 2, pattern: "record-N.webm" });
  await page.setInputFiles("#folderInput", tmp);
  const final = await readReport(page);
  assert.equal(final.keep_prefix, false);
  assert.equal(final.segments[0].start_ms, 3000);
  assert.deepEqual(final.missing, [1]);
  await page.locator("#sample").click();
  await page.locator("#summary").filter({hasText:"98 帧"}).waitFor();
  assert.equal(await page.locator("#slots button").count(), 16);
  assert.deepEqual(faults, []);
  await page.close();
});

test("Web Crypto and Node agree on a corrupted but structurally valid recording", async t => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "webmrescue-integrity-"));
  t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
  fs.cpSync(input, tmp, { recursive: true });
  const build = spawnSync(process.execPath, [cli, "--manifest", "capture.json", "--print-checksummed-manifest"],
    { cwd: tmp, encoding: "utf8" });
  assert.equal(build.status, 0);
  const spec = JSON.parse(build.stdout);
  fs.writeFileSync(path.join(tmp, "capture.json"), build.stdout);
  const browser = await chromium.launch({ channel: process.env.CHROME_CHANNEL || "chrome" });
  t.after(() => browser.close());
  const { page, faults } = await open(browser, 1280, 720);
  await page.setInputFiles("#folderInput", tmp);
  const intact = await readReport(page);
  assert.deepEqual(intact.integrity, {checked: 16, mismatched: []});
  assert.equal(intact.segments[0].frames, 110);
  const path7 = path.join(tmp, "chunks/007.bin");
  const buf = fs.readFileSync(path7);
  buf[Math.floor(buf.length / 2)] ^= 1;
  fs.writeFileSync(path7, buf);
  await page.setInputFiles("#folderInput", tmp);
  for (const prefix of [false, true]) {
    if (prefix) await page.locator("#prefix").check();
    const run = spawnSync(process.execPath, [cli, "--manifest", "capture.json", "--json",
      ...(prefix ? ["--keep-prefix"] : [])], { cwd: tmp, encoding: "utf8" });
    const actual = await readReport(page);
    assert.equal(run.status, 0);
    assert.deepEqual(actual, JSON.parse(run.stdout).report);
    assert.deepEqual(actual.integrity.mismatched, [7]);
    assert.ok(!JSON.stringify(actual).includes(spec.sha256[0]));
    assert.match(await page.locator(".gap").textContent(), /7 号摘要不符/);
  }
  fs.writeFileSync(path.join(tmp, "chunks/000.bin"), "wrong");
  await page.setInputFiles("#folderInput", tmp);
  assert.equal((await readReport(page)).error, "header_mismatch");
  assert.equal(await page.locator(".segment").count(), 0);
  fs.writeFileSync(path.join(tmp, "capture.json"), JSON.stringify({...spec, sha256:null}));
  await page.setInputFiles("#folderInput", tmp);
  await page.locator("#notice").filter({hasText:"sha256"}).waitFor();
  assert.ok(await page.locator("#report").isDisabled());
  assert.deepEqual(faults, []);
  await page.close();
});

test("built-in AV and alpha examples play and export the CLI bytes", async t => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "webmrescue-tracks-"));
  t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
  const browser = await chromium.launch({ channel: process.env.CHROME_CHANNEL || "chrome" });
  t.after(() => browser.close());
  const { page, faults } = await open(browser, 1366, 860);
  for (const [example, slots] of [["av", 20], ["alpha", 18]]) {
    await page.locator("#examples").selectOption(example);
    await page.waitForFunction(() => document.querySelector("video").readyState >= 2);
    assert.equal(await page.locator("#slots button").count(), slots);
    const work = path.join(tmp, example);
    fs.cpSync(path.join(root, "fixtures/chrome", example), work,
      { recursive: true, filter: p => path.basename(p) !== "007.bin" });
    const run = spawnSync(process.execPath, [cli, "--manifest", "capture.json", "--json", "--export"],
      { cwd: work, encoding:"utf8" });
    assert.equal(run.status, 0);
    const report = await readReport(page);
    assert.deepEqual(report, JSON.parse(run.stdout).report);
    assert.equal(report.segments.length, 2);
    if (example === "av") {
      assert.equal(await page.locator("#benefit").textContent(), "63 个音频包");
      assert.ok(await page.locator("#prefix").isHidden());
      await page.locator("#report").click();
      assert.match(await page.locator("#details").textContent(), /预热/);
      await page.keyboard.press("Escape");
    } else {
      assert.ok(await page.locator("#sound").isHidden());
      assert.ok(await page.locator("#prefix").isVisible());
      assert.ok(await page.locator("#screen.checker").isVisible());
    }
    assert.ok(await page.locator("#video").evaluate(v => v.muted));
    for (const [width, height] of [[320, 660], [390, 844], [800, 900], [1366, 860]]) {
      await page.setViewportSize({width, height});
      await page.evaluate(() => {
        document.activeElement.blur();
        window.scrollTo(0, 0);
        return new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
      });
      assert.ok(await page.evaluate(() => document.body.scrollWidth <= innerWidth &&
        [".controls", "#slots", "#slots [aria-pressed=true]"].every(s => {
          const box = document.querySelector(s);
          return box.scrollWidth <= box.clientWidth + 1;
        })), example + " overflow at " + width);
      if (process.env.CAPTURE_DIR) {
        await page.screenshot({path:path.join(process.env.CAPTURE_DIR, example + width + ".png"), fullPage:true});
      }
    }
    if (example === "av") {
      await page.locator("#sound").click();
      assert.equal(await page.locator("#sound").getAttribute("aria-label"), "静音");
      assert.equal(await page.locator("#video").evaluate(v => v.muted), false);
    }
    await page.locator("#advance").click();
    await page.waitForFunction(ms => document.querySelector("video").currentTime * 1000 > ms + 50,
      report.segments[1].start_ms);
    await page.locator("#playback").click();
    assert.ok((await download(page, page.locator(".segment .plain").nth(1))).equals(
      fs.readFileSync(path.join(work, "recovered-2.webm"))));
    await page.locator("#slots button").nth(slots-1).click();
    await page.waitForSelector(".segment");
    await page.locator("#reset").click();
    await page.waitForSelector(".segment");
    assert.match(await page.locator("#summary").textContent(), /70 帧/);
  }
  await page.locator("#examples").selectOption("voyage");
  await page.locator("#summary").filter({hasText:"98 帧"}).waitFor();
  assert.equal(await page.locator("#slots button").count(), 16);
  assert.ok(await page.locator("#sound").isHidden());
  assert.ok(await page.locator("#screen.checker").count() === 0);
  assert.deepEqual(faults, []);
  await page.close();
});

test("late audio exposes source bytes and seek points, with decoded peaks only for the current input", async t => {
  const browser = await chromium.launch({ channel: process.env.CHROME_CHANNEL || "chrome" });
  t.after(() => browser.close());
  const { page, faults } = await open(browser, 1280, 800, "#late-audio");
  const detail = page.locator("#audioDetail");
  const wave = page.locator("#wave");
  async function firstPeakPosition() {
    if (!await wave.isVisible()) return null;
    return wave.evaluate(canvas => {
      const { width, height } = canvas;
      const { data } = canvas.getContext("2d").getImageData(0, 0, width, height);
      // A silent baseline alone must not pass for decoded signal.
      for (let x = 0; x < width; x++) {
        let run = 0;
        for (let i = 4 * x; i < data.length; i += 4 * width) {
          const green = data[i] === 8 && data[i+1] === 101 && data[i+2] === 84 && data[i+3] > 0;
          run = green ? run + 1 : 0;
          if (run >= 3) return x / width;
        }
      }
      return null;
    });
  }
  assert.equal(await page.locator("#examples").inputValue(), "late");
  await detail.filter({ hasText: "晚 658 ms" }).waitFor();
  assert.match(await detail.innerText(), /10 帧/);
  assert.equal(await firstPeakPosition(), null);
  for (const [button, seconds] of [["#firstSound", 0.658], ["#warmSound", 0.775]]) {
    await page.click(button);
    await page.waitForFunction(target => {
      const video = document.querySelector("video");
      return video.readyState >= 2 && !video.seeking && Math.abs(video.currentTime - target) < 0.002;
    }, seconds);
  }
  await page.click("#verify");
  await page.waitForSelector("#validation[data-state=passed]", { timeout: 20000 });
  await page.locator("#audioHint").filter({ hasText: "解码峰值" }).waitFor();
  const summary = await readSummary(page);
  assert.deepEqual(summary.report.missing, []);
  assert.equal(summary.report.segments.length, 1);
  const [segment] = summary.report.segments;
  assert.equal(segment.frames, 70);
  assert.equal(segment.audio.packets, 70);
  assert.equal(segment.onset.offset_ms, 658);
  assert.equal(segment.onset.leading_frames, 10);
  const peak = await firstPeakPosition();
  const duration = Math.max(segment.last_ms, segment.audio.last_ms + 60);
  assert.ok(peak !== null && peak >= 658 / duration, "decoded signal must follow the video-only lead");
  // In chunk 001 the 963-byte SimpleBlock payload begins at 4771 with a 4-byte frame header.
  assert.deepEqual(segment.onset.first_packet, {
    first_chunk: 1, first_offset: 4775, last_chunk: 1, end_offset: 5734, bytes: 959
  });
  assert.equal(summary.decode.status, "passed");
  assert.equal(summary.decode.segments[0].video, 70);
  assert.equal(summary.decode.segments[0].audio, 70);
  assert.doesNotMatch(JSON.stringify(summary), /"[^"]*(?:peaks|envelope|waveform|pcm)[^"]*":/i);

  await page.locator("#slots button").nth(7).click();
  const changed = await readSummary(page);
  assert.deepEqual(changed.report.missing, [7]);
  assert.equal(changed.decode, undefined);
  assert.equal(await firstPeakPosition(), null);
  await page.selectOption("#examples", "voyage");
  await page.locator("#summary").filter({ hasText: "98 帧" }).waitFor();
  assert.ok(await detail.isHidden());
  await page.selectOption("#examples", "late");
  await detail.filter({ hasText: "晚 658 ms" }).waitFor();
  assert.equal(await page.locator("#slots [aria-pressed=true]").count(), 0);
  assert.deepEqual((await readReport(page)).missing, []);
  assert.equal(await firstPeakPosition(), null);
  assert.deepEqual(faults, []);
});

test("WebCodecs checks each recovered track and never reuses stale results", async t => {
  const browser = await chromium.launch({ channel: process.env.CHROME_CHANNEL || "chrome" });
  t.after(() => browser.close());
  const { page, faults } = await open(browser, 1280, 800);
  async function verify(state) {
    await page.locator("#verify").click();
    await page.waitForSelector("#validation[data-state]", { timeout: 20000 });
    const summary = await readSummary(page);
    assert.equal(summary.decode.engine, "WebCodecs");
    assert.equal(summary.decode.status, state, JSON.stringify(summary.decode));
    assert.equal(await page.locator("#validation").getAttribute("data-state"), state);
    return summary;
  }
  for (const example of ["voyage", "av", "alpha"]) {
    if (example !== "voyage") await page.locator("#examples").selectOption(example);
    const {report, decode} = await verify("passed");
    assert.equal(await page.locator(".caption .proof.passed").count(), 2);
    assert.equal(decode.segments.length, 2);
    for (const [i, result] of decode.segments.entries()) {
      const segment = report.segments[i];
      assert.equal(result.status, "passed");
      assert.equal(result.video, segment.frames);
      assert.equal(result.alpha, example === "alpha" ? segment.frames : 0);
      assert.equal(result.audio, segment.audio?.packets || 0);
      if (example === "av") {
        assert.match(result.audio_clock, /^(packet_pts|sample_clock)$/);
        assert.ok(result.max_audio_delta_us >= 0 && result.max_audio_delta_us <= 20000);
      }
    }
    await page.locator("#verify").click();
    assert.equal(await page.locator("#details .proof.passed").count(), 2);
    await page.keyboard.press("Escape");
    for (const width of [320, 800, 1366]) {
      await page.setViewportSize({width, height:840});
      assert.ok(await page.evaluate(() => document.body.scrollWidth <= innerWidth &&
        [...document.querySelectorAll(".caption,.footnote")].every(el => el.scrollWidth <= el.clientWidth + 1)),
        example + " at " + width);
    }
  }
  await page.locator("#examples").selectOption("voyage");
  await page.locator("#verify").waitFor();
  await page.evaluate(() => {
    document.getElementById("verify").click();
    document.querySelectorAll("#slots button")[8].click();
  });
  await page.locator("#summary").filter({hasText:"86 帧"}).waitFor();
  assert.equal((await readSummary(page)).decode, undefined);
  assert.equal(await page.locator(".caption .proof").count(), 0);
  await page.locator("#prefix").check();
  const plus = await verify("passed");
  assert.equal(plus.decode.segments.reduce((n,s) => n + s.video, 0), 94);
  await page.locator("#slots button").nth(0).click();
  assert.equal((await readSummary(page)).decode, undefined);
  assert.ok(await page.locator("#verify").isHidden());

  // A valid WebM envelope and VP8 header, but only two bytes of compressed data.
  // Structural acceptance must remain distinct from a decoder rejecting the frame.
  const broken = Buffer.from("1a45dfa3874282847765626d18538067ff1549a966801654ae6b97" +
    "ae95d781018381018685565f565038e086b08101ba81011f43b67595e78100" +
    "a390810000803000009d012a01000100aabb", "hex");
  await page.setInputFiles("#fileInput", {name:"broken.webm", mimeType:"video/webm", buffer:broken});
  const rejected = await verify("failed");
  assert.equal(rejected.report.segments[0].frames, 1);
  assert.match(rejected.decode.segments[0].reason, /^(decoder|count)$/);
  assert.deepEqual(faults, []);
  await page.close();
});

test("trace a frame in the report and compare the original bytes with the CLI", async t => {
  const browser = await chromium.launch({ channel: process.env.CHROME_CHANNEL || "chrome" });
  t.after(() => browser.close());
  const {page, faults} = await open(browser, 1366, 860);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "webmrescue-trace-"));
  t.after(() => fs.rmSync(tmp, {recursive:true, force:true}));
  for (const name of ["capture.json", "chunks"]) {
    fs.cpSync(path.join(root, "fixtures", name), path.join(tmp, name), {recursive:true});
  }
  await page.setInputFiles("#folderInput", tmp);
  await page.locator("#summary").filter({hasText:"20 帧"}).waitFor();
  await page.locator("#report").click();
  const field = page.locator("#traceMs");
  const result = page.locator(".traceAnswer");
  const query = async ms => {
    await field.fill(String(ms));
    await field.press("Enter");
  };
  await query("1e2");
  await result.filter({hasText:"整数毫秒"}).waitFor();
  await query(2200);
  await result.filter({hasText:"不在任何片段"}).waitFor();
  const gap = JSON.parse(await download(page, page.locator("#save")));
  assert.deepEqual(gap.trace, {requested_ms:2200, frame:null});
  await query(3150);
  await result.filter({hasText:/4178\s字节/}).waitFor();
  for (const width of [320, 390, 1366]) {
    await page.setViewportSize({width, height:800});
    await page.locator("#dialog").evaluate(d => {d.scrollTop = 0;});
    assert.ok(await page.evaluate(() => ["#dialog", ".trace", ".traceAnswer"].every(s => {
      const node = document.querySelector(s);
      return node.scrollWidth <= node.clientWidth + 1;
    })), "trace form overflow at " + width);
    if (process.env.CAPTURE_DIR) {
      await page.screenshot({path:path.join(process.env.CAPTURE_DIR, "trace" + width + ".png")});
    }
  }
  const run = spawnSync(process.execPath, [cli, "--json", "--trace-ms", "3150"],
      {cwd:root, encoding:"utf8"});
  assert.equal(run.status, 0);
  const actual = JSON.parse(await download(page, page.locator("#save")));
  assert.deepEqual(actual.trace, JSON.parse(run.stdout).trace);
  await field.fill("0");
  assert.equal(JSON.parse(await download(page, page.locator("#save"))).trace, undefined);
  await page.keyboard.press("Escape");
  await page.locator("#sample").click();
  await page.locator("#examples").selectOption("alpha");
  await page.locator("#report").click();
  await page.locator(".trace button").click();
  await result.filter({hasText:"Alpha"}).waitFor();
  const alpha = JSON.parse(await download(page, page.locator("#save")));
  assert.ok(alpha.trace.frame.alpha.bytes > 0);
  assert.ok(!JSON.stringify(alpha.trace).includes("payload"));
  assert.deepEqual(faults, []);
  await page.close();
});

test("multiple missing slots keep separate runs and match actual CLI exports", async t => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "webmrescue-bursts-"));
  t.after(() => fs.rmSync(tmp, { recursive:true, force:true }));
  const browser = await chromium.launch({ channel: process.env.CHROME_CHANNEL || "chrome" });
  t.after(() => browser.close());
  const {page, faults} = await open(browser, 1366, 860, "#missing=3,9");
  const slots = page.locator("#slots button");
  assert.ok(await page.locator("#multi").isChecked());
  assert.equal(await page.locator("#slots [aria-pressed=true]").count(), 2);
  assert.equal(await page.locator(".segment").count(), 3);
  assert.equal(await page.locator(".gap").count(), 2);
  assert.ok(await page.locator("#segments").evaluate(box => box.scrollHeight <= box.clientHeight + 1));
  assert.match(await page.locator("#summary").textContent(), /74 帧/);
  if (process.env.CAPTURE_DIR) {
    await page.screenshot({path:path.join(process.env.CAPTURE_DIR, "multiple.png"), fullPage:true});
  }
  fs.cpSync(input, tmp, {recursive:true, filter:p => !["003.bin","009.bin"].includes(path.basename(p))});
  for (const prefix of [false, true]) {
    if (prefix) await page.locator("#prefix").check();
    const out = prefix ? "plus" : "intact";
    const run = spawnSync(process.execPath, [cli, "--manifest", "capture.json", "--json", "--export",
      "--out-dir", out, ...(prefix ? ["--keep-prefix"] : [])], {cwd:tmp, encoding:"utf8"});
    assert.equal(run.status, 0);
    const report = await readReport(page);
    assert.deepEqual(report, JSON.parse(run.stdout).report);
    assert.deepEqual(report.segments.map(s => s.frames), prefix ? [21,27,38] : [12,24,38]);
    for (let i = 0; i < 3; i++) {
      const bytes = await download(page, page.locator(".segment .plain").nth(i));
      assert.ok(bytes.equals(fs.readFileSync(path.join(tmp, out, "recovered-" + (i+1) + ".webm"))));
    }
  }
  await page.locator("#verify").click();
  await page.waitForSelector("#validation[data-state=passed]");
  assert.equal(await page.locator(".caption .passed").count(), 3);
  await slots.nth(4).click();
  const burst = await readReport(page);
  assert.deepEqual(burst.missing, [3,4,9]);
  assert.deepEqual(burst.gaps.flatMap(g => g.missing), [3,4,9]);
  await slots.nth(4).click();
  await page.locator("#multi").uncheck();
  assert.deepEqual((await readReport(page)).missing, [9]);
  await page.locator("#multi").check();
  await slots.nth(0).click();
  assert.equal((await readReport(page)).error, "missing_header");
  await page.locator("#reset").click();
  await page.locator("#summary").filter({hasText:"110 帧"}).waitFor();
  await slots.nth(5).click();
  await slots.nth(6).click();
  await slots.nth(13).click();
  assert.deepEqual((await readReport(page)).missing, [5,6,13]);
  await page.locator("#examples").selectOption("av");
  assert.deepEqual((await readReport(page)).missing, [7]);
  assert.ok(!await page.locator("#multi").isChecked());
  assert.deepEqual(faults, []);
  await page.close();

  for (const [hash, count] of [["#missing=3,9&prefix=1",86], ["#missing=8&prefix=1",94],
      ["#missing=3,03",98], ["#missing=16",98], ["#missing=8&file=x",98]]) {
    const {page:small, faults:errors} = await open(browser, 320, 700, hash);
    assert.match(await small.locator("#summary").textContent(), new RegExp(count + " 帧"));
    assert.ok(await small.evaluate(() => document.body.scrollWidth <= innerWidth &&
      document.querySelector("#slots").scrollWidth <= document.querySelector("#slots").clientWidth + 1));
    assert.deepEqual(errors, []);
    await small.close();
  }
});

test("keyboard ZIP download includes only the current media, trace and decode snapshot", async t => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "webmrescue-zip-"));
  t.after(() => fs.rmSync(tmp, {recursive:true, force:true}));
  const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
  t.after(() => browser.close());
  const {page, faults} = await open(browser, 390, 844, "#missing=3,9");
  const archive = page.locator("#archive");
  await page.locator("#verify").click();
  await page.locator("#validation[data-state=passed]").waitFor();
  await page.locator("#report").click();
  await page.locator("#traceMs").fill("3000");
  await page.locator("#traceMs").press("Enter");
  await page.locator(".traceAnswer").filter({hasText:"02.933"}).waitFor();
  const summary = JSON.parse(await download(page, page.locator("#save")));
  assert.equal(summary.trace.frame.pts_ms, 2933);
  assert.deepEqual(summary.decode.segments.map(s => s.video), [12,24,38]);
  await page.keyboard.press("Escape");
  await page.keyboard.press("Tab");
  assert.ok(await archive.evaluate(button => document.activeElement === button));
  const [file] = await Promise.all([page.waitForEvent("download"), page.keyboard.press("Enter")]);
  assert.equal(file.suggestedFilename(), "webmrescue.zip");
  fs.cpSync(input, tmp, {recursive:true, filter:p => !["003.bin","009.bin"].includes(path.basename(p))});
  const cliRun = spawnSync(process.execPath, [cli, "--manifest", "capture.json", "--json",
    "--export", "--out-dir", "files"], {cwd:tmp, encoding:"utf8"});
  assert.equal(cliRun.status, 0, cliRun.stderr);
  const expected = JSON.parse(cliRun.stdout);
  assert.deepEqual(summary.report, expected.report);
  const result = spawnSync("python3", ["-B", "-c",
    "from archive_check import check_zip, Path; import sys; " +
    "check_zip(Path(sys.argv[1]).read_bytes(), sys.stdin.buffer.read(), Path(sys.argv[2]))",
    await file.path(), path.join(tmp,"files")], {cwd:path.join(root, "tools"), encoding:"utf8",
    input:JSON.stringify({...summary, exported:expected.exported}, null, 2)});
  assert.equal(result.status, 0, result.stderr);
  // Change the input in the same event turn as the request. A worker reply
  // for the previous generation must not trigger a later download.
  const late = [];
  page.on("download", d => late.push(d.suggestedFilename()));
  await page.evaluate(() => {
    document.querySelector("#archive").click();
    document.querySelector("#slots button").click();
  });
  await page.locator("#summary").filter({hasText:"没有可导出"}).waitFor();
  assert.ok(await archive.isDisabled());
  await page.locator("#reset").click();
  await page.locator("#summary").filter({hasText:"110 帧"}).waitFor();
  assert.ok(await archive.isEnabled());
  assert.deepEqual(late, []);
  const next = await readSummary(page);
  assert.equal(next.trace, undefined);
  assert.equal(next.decode, undefined);
  assert.deepEqual(faults, []);
});

test("bare folders require explicit bounds and never use a nested decoy or bypass capture.json", async t => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "webmrescue-bounds-"));
  t.after(() => fs.rmSync(tmp, {recursive:true, force:true}));
  const dir = path.join(tmp, "private-directory-name");
  fs.mkdirSync(path.join(dir, "nested"), {recursive:true});
  for (const n of [0,1,3,4]) {
    fs.copyFileSync(path.join(root, "fixtures/chunks/00" + n + ".bin"),
      path.join(dir, "cam-0" + (41 + n) + ".part"));
  }
  fs.writeFileSync(path.join(dir, "nested/cam-043.part"), "unrelated");
  const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
  t.after(() => browser.close());
  const {page, faults} = await open(browser, 920, 800);
  const start = page.locator("#firstSlot"), end = page.locator("#lastSlot");
  const accept = page.getByRole("button", {name:"确认并分析"});
  const choose = async () => {
    await page.setInputFiles("#folderInput", dir);
    await accept.waitFor();
    assert.equal(await start.inputValue(), "");
    assert.equal(await end.inputValue(), "");
    assert.ok(await accept.isDisabled());
    assert.ok(await page.locator("#archive").isDisabled());
    assert.ok(await page.locator("#report").isDisabled());
    assert.equal(await page.locator(".segment").count(), 0);
    assert.match(await page.locator("#details").textContent(), /4 个 cam-NNN.part/);
  };
  await choose();
  await page.keyboard.press("Escape");
  await page.locator("#summary").filter({hasText:"已取消"}).waitFor();
  assert.equal(await page.locator("#firstSlot").count(), 0);
  await choose();
  await start.fill("42");
  await end.fill("45");
  assert.ok(await accept.isDisabled());
  await start.fill("41");
  for (const value of ["44", "45.0", "1e2", "-1", "99999999999", "65577"]) {
    await end.fill(value);
    assert.ok(await accept.isDisabled());
  }
  await end.fill("45");
  assert.ok(await accept.isEnabled());
  assert.match(await page.locator("#rangeStatus").textContent(), /共 5 片，缺 1 个文件/);
  for (const width of [320,390,920]) {
    await page.setViewportSize({width, height:740});
    assert.ok(await page.locator("#dialog").evaluate(d => d.scrollWidth <= d.clientWidth));
    if (process.env.CAPTURE_DIR) {
      await page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))));
      await page.screenshot({path:path.join(process.env.CAPTURE_DIR,"bounds" + width + ".png"),
        animations:"disabled"});
    }
  }
  await end.press("Enter");
  await page.locator("#summary").filter({hasText:"20 帧"}).waitFor();
  const known = spawnSync(process.execPath, [cli, "--json", "--chunks", dir, "--range", "41:45"],
    {encoding:"utf8"});
  assert.equal(known.status, 0, known.stderr);
  const actual = await readSummary(page);
  assert.deepEqual(actual, JSON.parse(known.stdout));
  assert.deepEqual(actual.report.missing, [43]);
  assert.equal(actual.report.segments[1].source.first_chunk, 44);
  assert.ok(!JSON.stringify(actual).includes("private-directory-name"));
  await page.locator("#prefix").check();
  assert.deepEqual(await readReport(page), {...actual.report, keep_prefix:true});

  await choose();
  await start.fill("40");
  await end.fill("46");
  assert.match(await page.locator("#rangeStatus").textContent(), /首片缺失/);
  await accept.click();
  const absent = await readReport(page);
  assert.equal(absent.error, "missing_header");
  assert.deepEqual(absent.missing, [40,43,46]);
  assert.ok(await page.locator("#archive").isDisabled());
  assert.ok(!fs.existsSync(path.join(dir,"capture.json")));

  fs.writeFileSync(path.join(dir, "other-0.bin"), "wrong");
  await page.setInputFiles("#folderInput", dir);
  await page.locator("#notice").filter({hasText:"多种命名"}).waitFor();
  fs.writeFileSync(path.join(dir, "capture.json"), "{broken");
  await page.setInputFiles("#folderInput", dir);
  await page.locator("#notice").filter({hasText:"无法解析 capture.json"}).waitFor();
  assert.equal(await page.locator("#firstSlot").count(), 0);
  assert.deepEqual(faults, []);
});

test("loss profile matches the CLI without replacing active media or real folder inputs", async t => {
  const browser = await chromium.launch({channel:"chrome"});
  t.after(() => browser.close());
  const {page, faults} = await open(browser, 390, 820, "#missing=3,9");
  const expected = manifest => {
    const result = spawnSync(process.execPath, [cli, "--manifest", manifest, "--loss-profile", "--json"]);
    assert.equal(result.status, 0);
    return JSON.parse(result.stdout);
  };
  const row = page.locator("#impactRows button").first();
  const video = () => page.locator("#video").getAttribute("src");
  const mediaBefore = await video();
  await page.locator("#compare").press("Enter");
  await row.waitFor();
  assert.equal(await row.getAttribute("data-chunk"), "12");
  const compare = async file => assert.deepEqual(JSON.parse(await download(page, page.locator("#saveImpact"))), expected(file));
  await compare(path.join(input, "capture.json"));
  assert.equal(await video(), mediaBefore);
  assert.match(await page.locator("#summary").textContent(), /74 帧/);
  await page.selectOption("#impactSort", "number");
  assert.equal(await row.getAttribute("data-chunk"), "0");
  await page.selectOption("#impactSort", "gain");
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  await row.press("Enter");
  await page.waitForSelector("#benefit:text('多保留 12 帧')");
  await page.waitForFunction(() => {
    const video = document.getElementById("video");
    return video.readyState >= 2 && !video.seeking && Math.abs(video.currentTime - 5.022) < 0.002;
  });
  assert.equal(await page.locator("#slots [aria-pressed=true]").count(), 1);
  assert.equal(await page.isChecked("#multi"), false);
  assert.equal(await page.isVisible("#impact"), false);
  await page.click("#verify");
  await page.waitForSelector("#validation[data-state=passed]");
  await page.click("#compare");
  await page.locator("#impactRows button[data-chunk='0']").click();
  await page.waitForSelector("#summary:text('没有可导出')");
  await page.selectOption("#examples","av");
  await page.waitForSelector("#summary:text('57 帧')");
  await page.click("#compare");
  await compare(path.join(root, "fixtures/chrome/av/capture.json"));
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "webm-loss-"));
  t.after(() => fs.rmSync(tmp, {recursive:true, force:true}));
  fs.cpSync(path.join(root,"fixtures/chunks"), path.join(tmp,"chunks"), {recursive:true});
  const manifest = path.join(tmp,"capture.json");
  fs.copyFileSync(path.join(root,"fixtures/capture.json"), manifest);
  // Linux Chrome suppresses directory selection below 400 × 300.
  await page.setViewportSize({width:1024, height:820});
  await page.setInputFiles("#folderInput", tmp);
  await page.waitForSelector("#summary:text('20 帧')");
  await page.setViewportSize({width:390, height:820});
  await page.click("#compare");
  await compare(manifest);
  assert.equal(await page.locator("#impactRows button").count(), 0);
  assert.equal(await page.locator("#impactRows .impactRow").count(), 4);
  assert.deepEqual(faults, []);
});

// Decode the intact synthetic recording only in this independent oracle.
// Pixel formats can differ by a few RGB levels after browser color conversion.
// An alpha mask must survive the PNG round trip byte for byte.
function compareStill(example, pts, png) {
  const files = path.join(root, "fixtures/chrome", example, "chunks");
  const control = Buffer.concat(fs.readdirSync(files).filter(f => f.endsWith(".bin")).sort()
    .map(f => fs.readFileSync(path.join(files, f))));
  const decode = (input, args, filter) => {
    const r = spawnSync("ffmpeg", ["-nostdin", "-v", "error", "-xerror", ...args, "-i", "pipe:0",
      "-map", "0:v:0", "-vf", filter, "-frames:v", "1", "-pix_fmt", "rgba",
      "-f", "rawvideo", "pipe:1"], {input, maxBuffer: 8 * 1024 * 1024});
    assert.equal(r.status, 0, r.stderr?.toString());
    return r.stdout;
  };
  assert.equal(png.subarray(1, 4).toString(), "PNG");
  const pixels = decode(png, [], "null");
  const source = decode(control, ["-copyts", "-c:v", "libvpx"], "select=eq(pts\\," + pts + ")");
  assert.equal(pixels.length, source.length);
  assert.ok(source.length > 0);
  let difference = 0, count = 0, translucent = 0;
  for (let i = 0; i < source.length; i += 4) {
    const alpha = source[i+3];
    if (pixels[i+3] !== alpha) assert.fail("different opacity at pixel " + i/4);
    if (alpha > 0 && alpha < 255) translucent++;
    if (alpha >= 64) {
      for (let c = 0; c < 3; c++) difference += Math.abs(pixels[i+c] - source[i+c]);
      count += 3;
    }
  }
  assert.equal(translucent > 0, example === "alpha");
  console.log(example, pts, "ms, mean RGB delta", (difference / count).toFixed(3), "alpha matched");
  assert.ok(difference / count < 4);
}

test("gap pictures follow the original VP8 clock and export verified PNGs including opacity", async t => {
  const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
  t.after(() => browser.close());
  const {page, faults} = await open(browser, 1366, 860);
  for (const [name, a, b] of [["voyage", 3281, 4188], ["av", 1538, 2519], ["alpha",1598,2501]]) {
    if (name !== "voyage") await page.selectOption("#examples",name);
    await page.locator("#segments button.gap").first().press("Enter");
    for (const [side, pts] of [["before", a], ["after", b]]) {
      const panel = page.locator('.edge[data-side="' + side + '"]');
      await panel.locator("canvas:visible").waitFor();
      assert.match(await panel.locator("canvas").getAttribute("aria-label"), new RegExp(pts + " 毫秒"));
      const png = await download(page, panel.locator(".edgeFoot button"));
      compareStill(name, pts, png);
    }
    await page.keyboard.press("Escape");
    assert.ok((await readSummary(page)).decode === undefined);
  }
  assert.deepEqual(faults, []);
});

test("local backup matching agrees with the CLI and never changes the primary recording", async t => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "webmrescue-copies-"));
  t.after(() => fs.rmSync(tmp, { recursive:true, force:true }));
  const capture = path.join(tmp, "input");
  fs.cpSync(input, capture, {recursive:true});
  const args = ["--manifest", "capture.json"];
  function run(...extra) {
    const result = spawnSync(process.execPath, [cli, ...args, ...extra], {cwd:capture, encoding:"utf8"});
    assert.equal(result.status, 0, result.stdout);
    return JSON.parse(result.stdout);
  }
  const manifest = run("--print-checksummed-manifest");
  fs.writeFileSync(path.join(capture, "capture.json"), JSON.stringify(manifest));
  const copies = [7, 0, 7].map((slot, i) => {
    const dest = path.join(tmp, "unrelated-name-" + i);
    fs.copyFileSync(path.join(capture, "chunks", "00" + slot + ".bin"), dest);
    return dest;
  });
  fs.unlinkSync(path.join(capture, "chunks/000.bin"));
  const corrupted = path.join(capture, "chunks/007.bin");
  const changed = fs.readFileSync(corrupted);
  changed[changed.length >> 1] ^= 1;
  fs.writeFileSync(corrupted, changed);
  const flags = copies.flatMap(name => ["--backup", name]);
  const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
  t.after(() => browser.close());
  const {page, faults} = await open(browser, 960, 740);
  await page.setInputFiles("#folderInput", capture);
  await page.waitForSelector("#restoreLabel:text('选择备份')");
  assert.equal((await readSummary(page)).error, "missing_header");
  await page.setInputFiles("#backupInput", [corrupted]);
  await page.waitForSelector("#repairNote.unmatched");
  assert.equal(await page.locator(".segment").count(), 0);
  assert.deepEqual((await readSummary(page)).backup.unresolved, [0, 7]);
  await page.click("#restore");
  await page.waitForSelector("#restoreLabel:text('选择备份')");
  await page.setInputFiles("#backupInput", copies);
  await page.waitForSelector("#repairNote:has-text('0 → 110 帧')");
  const cliResult = run(...flags, "--json");
  assert.deepEqual(await readSummary(page), cliResult);
  assert.ok(!JSON.stringify(cliResult).includes("unrelated-name-"));
  assert.ok(!JSON.stringify(cliResult).includes(manifest.sha256[7]));
  const out = path.join(tmp, "cli");
  run(...flags, "--export", "--out-dir", out, "--json");
  const video = await download(page, page.locator(".segment .plain").first());
  assert.ok(video.equals(fs.readFileSync(path.join(out, "recovered-1.webm"))));
  await page.check("#prefix");
  assert.deepEqual(await readSummary(page), run(...flags, "--keep-prefix", "--json"));
  await page.click("#restore");
  await page.waitForSelector("#restoreLabel:text('选择备份')");
  assert.equal((await readReport(page)).error, "missing_header");
  assert.ok(!fs.existsSync(path.join(capture, "chunks/000.bin")));
  assert.deepEqual(fs.readFileSync(corrupted), changed);
  await page.setInputFiles("#folderInput", input);
  await page.waitForSelector("#summary:text('110 帧')");
  assert.ok(await page.locator("#restore").isHidden());
  assert.equal((await readSummary(page)).backup, undefined);
  assert.deepEqual(faults, []);
});
