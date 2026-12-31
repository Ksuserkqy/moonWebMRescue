// Exercise real downloads and decoder output from the two shipping editions.
const assert = require("node:assert/strict");
const {execFileSync} = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const {test} = require("node:test");
const {pathToFileURL} = require("node:url");
const {chromium} = require("playwright-core");

const root = path.resolve(__dirname, "..");
const cli = path.join(root, "_build/js/release/build/webmrescue.js");
const folder = path.join(root, "examples/late-audio");
const raw = Buffer.concat(Array.from({length:19}, (_, i) =>
  fs.readFileSync(path.join(folder, "chunks", String(i).padStart(3, "0") + ".bin"))));
// Independent byte boundaries and counts from ffprobe (audio_gap_check.py).
// Each pair lists the pictures and Opus packets in one retained segment.
const scenarios = [
  ["1", [raw.subarray(0,16676), raw.subarray(17026)], [[24,16],[46,53]]],
  ["2", [raw.subarray(0,16676), raw.subarray(17026,38893), raw.subarray(38923)],
    [[24,16],[24,27],[22,25]]],
  ["mixed", [raw.subarray(0,48357), raw.subarray(49431)], [[58,56],[10,12]]],
];
const live = process.env.VERIFY_PAGES_LIVE === "1";
const editions = live ? [["live", "https://ksuserkqy.github.io/moonWebMRescue/", 390]] :
  [["Pages", "pages/index.html", 390], ["offline", "webmrescue.html", 1366]];
const localName = "local-only-recording.webm";

function compareCli(flag, file) {
  const json = execFileSync(process.execPath, [cli, flag, file, "--json"], {encoding:"utf8"});
  assert.ok(!json.includes(file));
  return JSON.parse(json).report;
}

async function download(page, selector) {
  const [file] = await Promise.all([page.waitForEvent("download"), page.click(selector)]);
  return file.path();
}

async function summary(page) {
  await page.click("#report");
  const json = fs.readFileSync(await download(page, "#save"), "utf8");
  await page.keyboard.press("Escape");
  assert.doesNotMatch(json, /local-only-recording|file:\/\/|\/Users\/|\/private\/|\/home\//);
  return JSON.parse(json);
}

async function ready(page, count) {
  await page.waitForFunction(n => document.querySelectorAll(".segment").length === n &&
    document.querySelector("video").readyState >= 2 && !document.querySelector("#verify").disabled, count);
  assert.equal(await page.locator("#validation").getAttribute("data-state"), null);
  assert.equal(await page.locator(".caption .passed").count(), 0);
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
}

for (const [name, src, width] of editions) {
  test(name + " audio gaps: real damaged bytes, independent decoding and reimport", async t => {
    const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
    t.after(() => browser.close());
    const page = await browser.newPage({offline:!live, viewport:{width, height:860}});
    const requests = [], errors = [];
    page.setDefaultTimeout(15000);
    page.on("pageerror", e => errors.push(e.message));
    page.on("request", r => {
      if (r.url().startsWith("http")) requests.push([r.method(), r.url().split("#")[0]]);
    });
    const url = live ? src : pathToFileURL(path.join(root, "_build", src)).href;
    const response = await page.goto(url + "#audio-gap", {timeout:45000});
    if (live) {
      assert.equal(response.status(), 200);
      await page.context().setOffline(true);
    }
    const mode = id => page.locator('#audioLab button[data-cut="' + id + '"]');
    await page.waitForSelector("#audioLab");
    assert.equal(await page.locator("#examples").inputValue(), "late");
    let first;
    for (const [id, parts, counts] of scenarios) {
      // First case must be selected by the deep link, before any clicks.
      if (id !== "1") await mode(id).click();
      await ready(page, counts.length);
      assert.equal(await mode(id).getAttribute("aria-pressed"), "true");
      for (const control of ["#simulation", "#compare", "#restore"]) {
        assert.ok(await page.locator(control).isHidden(), control);
      }
      const file = await download(page, "#saveDamaged");
      const bytes = fs.readFileSync(file);
      assert.ok(bytes.equals(Buffer.concat(parts)), "wrong Cluster cut in mode " + id);
      const expected = compareCli("--input", file);
      if (id === "1") first = {bytes, expected};
      await page.click("#verify");
      await page.waitForSelector("#validation[data-state=passed]");
      const result = await summary(page);
      assert.deepEqual(result.report, expected);
      assert.deepEqual(result.report.missing, []);
      assert.deepEqual(result.decode.segments.map(s => [s.video, s.audio]), counts);
      assert.equal(result.report.gaps.length, counts.length - 1);
      for (const [i, gap] of result.report.gaps.entries()) {
        assert.equal(gap.discontinuity.reason, "audio_discontinuity");
        assert.deepEqual(gap.discarded, []);
        assert.equal(await page.locator(".clockBreak").count(), counts.length - 1);
        assert.equal(await page.locator("#timeline .loss").count(), 0);
        assert.ok(await page.locator("#skipKey").isHidden());
        if (id === "1") await page.click("#viewBreak");
        else if (id === "mixed") await page.locator("button.gap").nth(i).click();
        else await page.locator(".clockBreak").nth(i).click();
        for (const [side, ms] of [["before", expected.segments[i].last_ms], ["after", gap.resume_ms]]) {
          await page.locator('.edge[data-side="' + side + '"] canvas[aria-label*=" ' +
            ms + ' 毫秒"]:visible').waitFor();
        }
        await page.keyboard.press("Escape");
      }
    }

    await page.setViewportSize({width:width === 390 ? 1366 : 390, height:860});
    await mode("0").click();
    await ready(page, 1);
    assert.ok(await page.locator("#saveDamaged").isHidden());
    assert.ok(await page.locator("#simulation").isVisible());
    assert.ok(await page.locator("#viewBreak").isHidden());
    assert.equal(await page.locator(".clockBreak").count(), 0);
    assert.equal(await page.locator("#slots button").count(), 19);
    const original = await summary(page);
    assert.equal(original.decode, undefined);
    assert.deepEqual(original.report, compareCli("--manifest", path.join(folder, "capture.json")));

    await page.setInputFiles("#fileInput", {name:localName, mimeType:"video/webm", buffer:first.bytes});
    await ready(page, 2);
    assert.ok(await page.locator("#audioLab").isHidden());
    assert.ok(await page.locator("#saveDamaged").isHidden());
    assert.deepEqual((await summary(page)).report, first.expected);
    assert.deepEqual(errors, []);
    assert.deepEqual(requests, live ? [["GET", url]] : []);
  });
}
