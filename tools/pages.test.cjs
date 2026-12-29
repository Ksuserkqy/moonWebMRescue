// Run from a fresh, signed-out profile. No real user files or cookies.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const {execFileSync} = require("node:child_process");
const path = require("node:path");
const { createHash } = require("node:crypto");
const { pathToFileURL } = require("node:url");
const { test } = require("node:test");
const { chromium } = require("playwright-core");

const root = path.resolve(__dirname, "..");
const directory = path.join(root, "_build/pages");
const live = process.env.VERIFY_PAGES_LIVE === "1";
const url = live ? "https://ksuserkqy.github.io/moonWebMRescue/" :
  pathToFileURL(path.join(directory, "index.html")).href;

async function download(page, selector) {
  const [file] = await Promise.all([page.waitForEvent("download"), page.locator(selector).click()]);
  return fs.readFileSync(await file.path());
}

test("Pages only ships voyage and late audio and keeps working after disconnect", async t => {
  if (!live) assert.deepEqual(fs.readdirSync(directory), ["index.html"]);
  const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
  t.after(() => browser.close());
  const page = await browser.newPage({offline:!live, viewport:{width:1366,height:860}});
  const requests = [], errors = [];
  page.on("request", r => {
    if (r.url().startsWith("http")) requests.push([r.method(), r.url().split("#")[0]]);
  });
  page.on("pageerror", e => errors.push(e.message));
  page.on("console", e => { if (e.type() === "error") errors.push(e.text().slice(0, 100)); });
  const response = await page.goto(url, {waitUntil:"load", timeout:45000});
  assert.equal(await page.locator("#offline").isVisible(), live);
  if (live) {
    assert.equal(response.status(), 200);
    assert.equal(page.url(), url);
    assert.deepEqual(requests, [["GET", url]]);
    const html = await response.body();
    const saved = await download(page, "#offline");
    assert.ok(saved.equals(html), "download must be the original public HTML");
    // Chrome can send the download directly to its download manager. Only
    // page-observable requests during this explicit action can appear here.
    if (requests.length > 1) assert.deepEqual(requests.slice(1), [["GET", url + "index.html"]]);
    console.log("GET", url, response.status(), html.length, createHash("sha256").update(html).digest("hex"));
    await page.context().setOffline(true);
  } else {
    assert.ok(await page.locator("#offline").isHidden());
    assert.deepEqual(requests, []);
  }
  const beforeInspection = requests.slice();
  page.setDefaultTimeout(15000);
  await page.waitForFunction(() => document.querySelector("video").readyState >= 2);
  const demos = JSON.parse(await page.locator("#demo").textContent());
  const catalogs = JSON.parse(await page.locator("#catalogs").textContent());
  assert.deepEqual(Object.keys(demos), ["voyage", "late"]);
  assert.deepEqual(Object.keys(catalogs), ["voyage", "late"]);
  for (const [name, folder, count] of [
    ["voyage", "fixtures/chrome/voyage/chunks", 16],
    ["late", "examples/late-audio/chunks", 19]
  ]) {
    assert.equal(demos[name].length, count);
    assert.equal(catalogs[name].expected_count, count);
    for (const [i, encoded] of demos[name].entries()) {
      const file = path.join(root, folder, String(i).padStart(3, "0") + ".bin");
      const bytes = fs.readFileSync(file);
      assert.ok(bytes.equals(Buffer.from(encoded, "base64")), file);
      assert.equal(catalogs[name].sha256[i], createHash("sha256").update(bytes).digest("hex"), file);
    }
  }
  assert.deepEqual(await page.locator("#examples option").evaluateAll(items => items.map(o => o.value)),
    ["voyage", "late"]);
  assert.ok(await page.locator("#examples").isVisible());
  assert.ok(await page.locator("#kind").isHidden());
  assert.equal(await page.locator("#examples").inputValue(), "voyage");
  assert.equal(await page.locator("#slots button[aria-pressed=true]").innerText(), "07");
  assert.match(await page.locator("#summary").textContent(), /98 帧/);
  if (process.env.CAPTURE_DIR) {
    await page.screenshot({path: path.join(process.env.CAPTURE_DIR, "pages.png"),
      fullPage:true, animations:"disabled"});
  }
  await page.locator("#overlay").click();
  await page.waitForFunction(() => document.querySelector("video").currentTime > .1);
  await page.locator("#playback").click();
  await page.locator("#verify").click();
  await page.locator("#validation[data-state=passed]").waitFor();
  assert.equal(await page.locator(".caption .passed").count(), 2);
  const recovered = await download(page, ".segment:nth-child(1) .plain");
  assert.ok(recovered.length > 1024);
  await page.locator("#slots button").nth(8).click();
  await page.locator("#summary").filter({hasText:"86 帧"}).waitFor();
  await page.locator("#prefix").check();
  await page.locator("#summary").filter({hasText:"94 帧"}).waitFor();
  await page.locator("#slots button").nth(0).click();
  await page.locator("#summary").filter({hasText:"没有可导出"}).waitFor();
  assert.ok(await page.locator("#archive").isDisabled());
  await page.locator("#reset").click();
  await page.locator("#summary").filter({hasText:"110 帧"}).waitFor();
  await page.setInputFiles("#fileInput", {name:"recovered.webm", mimeType:"video/webm", buffer:recovered});
  await page.locator("#summary").filter({hasText:"48 帧"}).waitFor();
  await page.setInputFiles("#folderInput", path.join(root,"fixtures/chunks"));
  await page.locator("#lastSlot").waitFor();
  assert.equal(await page.locator("#firstSlot").inputValue(), "0");
  assert.equal(await page.locator("#lastSlot").inputValue(), "");
  await page.locator("#lastSlot").fill("4");
  await page.getByRole("button", {name:"确认并分析"}).click();
  await page.locator("#summary").filter({hasText:"20 帧"}).waitFor();
  assert.equal(await page.locator(".segment").count(), 2);
  assert.ok(await page.locator("#archive").isEnabled());
  await page.locator("#sample").click();
  await page.locator("#summary").filter({hasText:"98 帧"}).waitFor();
  await page.setViewportSize({width:320, height:720});
  assert.ok(await page.evaluate(() => document.body.scrollWidth <= innerWidth));
  await page.locator("#licenses").click();
  assert.match(await page.locator("#details").textContent(), /MIT License/);
  assert.deepEqual(errors, []);
  assert.deepEqual(requests, beforeInspection, "media operations must not request anything");
  console.log("Embedded chunks: voyage 16, late 19. Playback, decode, 98 → 86 → 94 → 0 → 110, save, reimport and numbered chunks passed");
  await page.close();
});

test("the late audio Pages link seeks and verifies both tracks after disconnect", async t => {
  const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
  t.after(() => browser.close());
  const page = await browser.newPage({offline:!live, viewport:{width:390,height:844}});
  const errors = [], requests = [];
  page.on("pageerror", e => errors.push(e.message));
  page.on("request", r => {
    if (r.url().startsWith("http")) requests.push([r.method(), r.url().split("#")[0]]);
  });
  await page.goto(url + "#late-audio", {waitUntil:"load", timeout:45000});
  if (live) await page.context().setOffline(true);
  page.setDefaultTimeout(15000);
  await page.waitForFunction(() => document.querySelector("video").readyState >= 2);
  assert.equal(await page.locator("#offline").isVisible(), live);
  assert.equal(await page.locator("#examples").inputValue(), "late");
  assert.ok(await page.locator("#examples").isVisible());
  assert.ok(await page.locator("#kind").isHidden());
  assert.match(await page.locator("#audioDetail").innerText(), /晚 658 ms/);
  await page.click("#firstSound");
  await page.waitForFunction(() => {
    const video = document.querySelector("video");
    return video.readyState >= 2 && !video.seeking && Math.abs(video.currentTime - 0.658) < 0.002;
  });
  await page.click("#verify");
  await page.locator("#validation[data-state=passed]").waitFor();
  await page.locator("#audioHint").filter({hasText:"解码峰值"}).waitFor();
  await page.locator("#wave").waitFor();
  assert.ok(await page.locator("#wave").evaluate(canvas => {
    const {data} = canvas.getContext("2d").getImageData(0, 0, canvas.width, canvas.height);
    for (let i = 0; i < data.length; i += 4) {
      if (data[i] === 8 && data[i+1] === 101 && data[i+2] === 84 && data[i+3]) return true;
    }
    return false;
  }), "decoded peaks must be visible on the audio canvas");
  await page.click("#report");
  const {report, decode} = JSON.parse(await download(page, "#save"));
  assert.deepEqual(report.missing, []);
  assert.equal(report.segments.length, 1);
  assert.equal(report.segments[0].frames, 70);
  assert.equal(report.segments[0].audio.packets, 70);
  assert.equal(report.segments[0].onset.offset_ms, 658);
  assert.deepEqual(decode.segments.map(s => [s.video, s.audio]), [[70, 70]]);
  await page.keyboard.press("Escape");
  await page.selectOption("#examples", "voyage");
  await page.locator("#summary").filter({hasText:"98 帧"}).waitFor();
  assert.equal(await page.locator("#slots button[aria-pressed=true]").innerText(), "07");
  assert.ok(await page.locator("#audioDetail").isHidden());
  assert.deepEqual(errors, []);
  assert.deepEqual(requests, live ? [["GET", url]] : []);
  await page.close();
});

test("a shared Pages link opens the requested two gaps with prefix recovery", async t => {
  const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
  t.after(() => browser.close());
  const page = await browser.newPage({offline:!live, viewport:{width:390,height:844}});
  const requests = [];
  page.on("request", r => {
    if (r.url().startsWith("http")) requests.push([r.method(), r.url().split("#")[0]]);
  });
  await page.goto(url + "#missing=3,9&prefix=1", {timeout:45000});
  await page.context().setOffline(true);
  await page.locator("#summary").filter({hasText:"86 帧"}).waitFor({timeout:10000});
  assert.equal(await page.locator(".segment").count(), 3);
  assert.ok(await page.locator("#multi").isChecked());
  assert.ok(await page.locator("#prefix").isChecked());
  await page.locator("#verify").click();
  await page.locator("#validation[data-state=passed]").waitFor({timeout:15000});
  assert.equal(await page.locator(".caption .passed").count(), 3);
  await page.locator("#report").click();
  const summary = JSON.parse(await download(page, "#save"));
  assert.deepEqual(summary.report.missing, [3,9]);
  assert.deepEqual(summary.decode.segments.map(s => s.video), [21,27,38]);
  await page.keyboard.press("Escape");
  const zip = await download(page, "#archive");
  const report = execFileSync("python3", ["-c", `
import io, sys, zipfile
with zipfile.ZipFile(io.BytesIO(sys.stdin.buffer.read())) as z:
    assert z.namelist() == [f"recovered-{n}.webm" for n in (1, 2, 3)] + ["webmrescue.json"]
    assert z.testzip() is None
    sys.stdout.buffer.write(z.read("webmrescue.json"))
  `], {input:zip});
  assert.deepEqual(JSON.parse(report), {...summary, exported:3});
  assert.deepEqual(requests, live ? [["GET", url]] : []);
  await page.close();
});

test("compare voyage loss cases offline and seek directly to the first additional frame", async t => {
  const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
  t.after(() => browser.close());
  const page = await browser.newPage({offline:!live, viewport:{width:360, height:800}});
  await page.goto(url, {waitUntil:"load", timeout:45000});
  if (live) await page.context().setOffline(true);
  await page.locator("#compare").click();
  const rows = page.locator("#impactRows button");
  await rows.first().waitFor();
  assert.equal(await rows.count(), 16);
  assert.equal(await rows.first().getAttribute("data-chunk"), "12");
  await rows.first().click();
  await page.waitForFunction(() => {
    const video = document.getElementById("video");
    return video.readyState >= 2 && !video.seeking && Math.abs(video.currentTime - 5.022) < 0.002;
  }, null, {timeout:9000});
  assert.match(await page.locator("#summary").textContent(), /98 帧/);
  assert.equal(await page.locator("#benefit").textContent(), "多保留 12 帧");
  await page.uncheck("#prefix");
  await page.waitForSelector("#summary:text('86 帧')");
});

test("compare gap edges offline with the keyboard and keep inspections inside each segment", async t => {
  const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
  t.after(() => browser.close());
  const page = await browser.newPage({offline:!live, viewport:{width:1366, height:860}});
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.goto(url, {waitUntil:"load", timeout:45000});
  await page.context().setOffline(true);
  page.setDefaultTimeout(10000);
  const left = page.locator(".edge[data-side=before]");
  const right = page.locator(".edge[data-side=after]");
  async function expectFrame(panel, ms) {
    await panel.locator("canvas[aria-label*=' " + ms + " 毫秒']:visible").waitFor();
    assert.ok(await panel.locator(".edgeFoot button").isEnabled());
  }
  await page.waitForFunction(() => document.querySelector("video").readyState >= 2);
  const player = await page.locator("#video").getAttribute("src");
  await page.locator("#timeline button.loss").press("Enter");
  await expectFrame(left,3281);
  await expectFrame(right,4188);
  assert.match(await left.innerText(), /6:48645, 6:59591/);
  assert.match(await right.innerText(), /8:43990, 8:64952/);
  assert.match(await page.locator("#edgeSummary").textContent(), /03.352.*04.188/);
  assert.equal(await left.locator(".plain").last().getAttribute("aria-disabled"), "true");
  assert.equal(await right.locator(".plain").first().getAttribute("aria-disabled"), "true");
  await left.locator(".plain").first().press("ArrowLeft");
  await expectFrame(left,3211);
  await right.locator(".plain").last().press("Enter");
  await expectFrame(right,4258);
  await expectFrame(left,3211);
  await left.locator(".edgeControls .link").click();
  await expectFrame(left,3281);
  for (const width of [320,390,740,1300]) {
    await page.setViewportSize({width, height:800});
    assert.ok(await page.locator("#edges").evaluate(d => d.scrollWidth <= d.clientWidth + 1));
  }
  await page.keyboard.press("Escape");
  assert.equal(await page.locator("#video").getAttribute("src"), player);
  await page.locator("#slots button").nth(15).click();
  await page.locator("button.gap").filter({hasText:"15 号"}).click();
  await left.locator("canvas:visible").waitFor();
  assert.equal(await right.locator("canvas").count(), 0);
  await page.keyboard.press("Escape");
  await page.locator("#slots button").nth(0).click();
  await page.locator("#summary").filter({hasText:"没有可导出"}).waitFor();
  assert.equal(await page.locator("button.gap").count(), 0);
  assert.deepEqual(errors, []);
});

test("an offline backup restores the selected hole, verifies the recovered frame, and can be undone", async t => {
  const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
  t.after(() => browser.close());
  const page = await browser.newPage({offline:!live, viewport:{width:390, height:844}});
  const errors = [];
  page.on("pageerror", e => errors.push(e.message));
  await page.goto(url, {waitUntil:"load", timeout:45000});
  await page.context().setOffline(true);
  page.setDefaultTimeout(10000);
  await page.locator("#restore").waitFor();
  await page.locator("#restore").press("Enter");
  await page.locator("#repairNote").filter({hasText:"98 → 110 帧"}).waitFor();
  assert.equal(await page.locator("#slots button.filled").innerText(), "07");
  await page.locator("#repairNote button").click();
  await page.waitForFunction(() => document.querySelector("#clock").textContent === "00:03.352");
  await page.click("#verify");
  await page.waitForSelector("#validation[data-state=passed]");
  await page.click("#report");
  const result = JSON.parse(await download(page, "#save"));
  assert.deepEqual(result.backup, {candidates:4, used:1, unresolved:[],
    fills:[{chunk:7, candidate_index:3, replaced:false}]});
  assert.equal(result.decode.segments[0].video, 110);
  assert.deepEqual(result.report.integrity, {checked:16, mismatched:[]});
  await page.keyboard.press("Escape");
  await page.click("#restore");
  await page.waitForSelector("#summary:text('98 帧')");
  assert.ok(await page.locator("#repairNote").isHidden());
  assert.equal(await page.locator("#validation").getAttribute("data-state"), null);
  assert.equal(await page.locator("#slots button.filled").count(), 0);
  await page.check("#multi");
  await page.locator("#slots button").nth(9).click();
  await page.click("#restore");
  await page.waitForSelector("#repairNote:has-text('仍有 1 片未找回')");
  await page.click("#report");
  const partial = JSON.parse(await download(page, "#save"));
  assert.deepEqual(partial.backup.unresolved, [9]);
  assert.deepEqual(partial.report.missing, [9]);
  await page.keyboard.press("Escape");
  await page.setViewportSize({width:320, height:800});
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  await page.click("#reset");
  await page.waitForSelector("#summary:text('110 帧')");
  assert.ok(await page.locator("#restore").isHidden());
  assert.deepEqual(errors, []);
});
