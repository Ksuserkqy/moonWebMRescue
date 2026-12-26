// Run from a fresh, signed-out profile. No real user files or cookies.
const assert = require("node:assert/strict");
const fs = require("node:fs");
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

test("Pages only ships the voyage demo and keeps working after disconnect", async t => {
  if (!live) assert.deepEqual(fs.readdirSync(directory), ["index.html"]);
  const browser = await chromium.launch({channel:process.env.CHROME_CHANNEL || "chrome"});
  t.after(() => browser.close());
  const page = await browser.newPage({offline:!live, viewport:{width:1366,height:860}});
  const requests = [], errors = [];
  page.on("request", r => {
    if (r.url().startsWith("http")) requests.push([r.method(), r.url()]);
  });
  page.on("pageerror", e => errors.push(e.message));
  page.on("console", e => { if (e.type() === "error") errors.push(e.text().slice(0, 100)); });
  const response = await page.goto(url, {waitUntil:"load", timeout:45000});
  if (live) {
    assert.equal(response.status(), 200);
    assert.equal(page.url(), url);
    const html = await response.body();
    const saved = await download(page, "#offline");
    assert.ok(saved.equals(html), "download must be the original public HTML");
    console.log("GET", url, response.status(), html.length, createHash("sha256").update(html).digest("hex"));
    await page.context().setOffline(true);
  } else {
    assert.ok(await page.locator("#offline").isHidden());
  }
  page.setDefaultTimeout(15000);
  await page.waitForFunction(() => document.querySelector("video").readyState >= 2);
  const demos = JSON.parse(await page.locator("#demo").textContent());
  assert.deepEqual(Object.keys(demos), ["voyage"]);
  assert.equal(demos.voyage.length, 16);
  for (const [i, encoded] of demos.voyage.entries()) {
    const file = "fixtures/chrome/voyage/chunks/" + String(i).padStart(3, "0") + ".bin";
    assert.ok(fs.readFileSync(path.join(root, file)).equals(Buffer.from(encoded, "base64")));
  }
  assert.equal(await page.locator("#examples option").count(), 1);
  assert.ok(await page.locator("#examples").isHidden());
  assert.equal(await page.locator("#kind").textContent(), "缺片示例");
  assert.match(await page.locator("#summary").textContent(), /98 帧/);
  if (process.env.CAPTURE_DIR) {
    await page.screenshot({path: path.join(process.env.CAPTURE_DIR, "pages.png"), fullPage:true});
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
  await page.locator("#reset").click();
  await page.locator("#summary").filter({hasText:"110 帧"}).waitFor();
  await page.setInputFiles("#fileInput", {name:"recovered.webm", mimeType:"video/webm", buffer:recovered});
  await page.locator("#summary").filter({hasText:"48 帧"}).waitFor();
  await page.locator("#sample").click();
  await page.locator("#summary").filter({hasText:"98 帧"}).waitFor();
  await page.setViewportSize({width:320, height:720});
  assert.ok(await page.evaluate(() => document.body.scrollWidth <= innerWidth));
  await page.locator("#licenses").click();
  assert.match(await page.locator("#details").textContent(), /MIT License/);
  assert.deepEqual(errors, []);
  assert.deepEqual(requests, live ? [["GET", url], ["GET", url + "index.html"]] : []);
  console.log("Original slots: 16; playback, decode, 98 → 86 → 94 → 0 → 110, save and reimport passed");
  await page.close();
});
