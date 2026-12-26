// Run against the built CLI, in fresh working directories without a fixture fallback.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync,
  readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { test } from "node:test";

const cli = resolve(import.meta.dirname, "../_build/js/release/build/webmrescue.js");
const fixture = resolve(import.meta.dirname, "../fixtures/chunks");

function sandbox(t) {
  const dir = mkdtempSync(join(tmpdir(), "webmrescue-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  mkdirSync(join(dir, "parts"));
  for (const [src, dest] of [["000", 41], ["001", 42], ["003", 44], ["004", 45]]) {
    copyFileSync(join(fixture, src + ".bin"), join(dir, "parts", "cam-" + dest + ".part"));
  }
  writeFileSync(join(dir, "capture.json"), JSON.stringify({
    mime: "video/webm", directory: "parts", pattern: "cam-NN.part",
    sequence_base: 41, expected_count: 5,
  }));
  return dir;
}

function run(cwd, status, ...args) {
  const result = spawnSync(process.execPath, [cli, "--json", ...args], { cwd, encoding: "utf8" });
  assert.equal(result.status, status, result.stderr || result.stdout);
  assert.equal(result.stderr, "");
  assert.ok(!result.stdout.includes(cwd));
  const data = JSON.parse(result.stdout);
  assert.equal(data.schema_version, 1);
  assert.equal(data.validation, "structure_only");
  assert.equal(data.error === null, status === 0);
  return data;
}

const manifest = ["--manifest", "capture.json"];
test("custom numbering, missing chunks, no writes by default and explicit export", t => {
  const dir = sandbox(t);
  const before = readdirSync(dir);
  const { report, exported } = run(dir, 0, ...manifest);
  assert.equal(exported, 0);
  assert.deepEqual(readdirSync(dir), before);
  assert.deepEqual(report.missing, [43]);
  assert.deepEqual(report.segments.map(s => s.frames), [10, 10]);
  assert.equal(report.segments[1].source.first_chunk, 44);
  assert.equal(report.gaps[0].start_ms, 2000);
  const batch = run(dir, 0, ...manifest, "--export", "--out-dir", "out");
  assert.equal(batch.exported, 2);
  assert.deepEqual(batch.report, report);
  const single = run(dir, 0, "--input", "out/recovered-2.webm");
  assert.equal(single.report.segments[0].start_ms, 3000);
  assert.equal(single.report.segments[0].frames, 10);
});

test("a conflict on the second output preserves both the first slot and existing bytes", t => {
  const dir = sandbox(t);
  writeFileSync(join(dir, "recovered-2.webm"), "old");
  const data = run(dir, 4, ...manifest, "--export");
  assert.equal(data.error, "output_exists");
  assert.equal(data.exported, 0);
  assert.ok(!existsSync(join(dir, "recovered-1.webm")));
  assert.equal(readFileSync(join(dir, "recovered-2.webm"), "utf8"), "old");
});

test("invalid or incomplete input cannot trigger any export", t => {
  const dir = sandbox(t);
  writeFileSync(join(dir, "parts/cam-41.part"), "");
  const data = run(dir, 3, ...manifest, "--export", "--out-dir", "out");
  assert.equal(data.error, "missing_header");
  assert.deepEqual(data.report.missing, [41, 43]);
  assert.ok(!existsSync(join(dir, "out")));
  assert.equal(run(dir, 2, "--input", "absent").error, "file_not_found");
  assert.equal(run(dir, 2, "--out-dir", "out").error, "export_required");
  assert.equal(run(dir, 2, "--input", "x", ...manifest).error, "multiple_inputs");
  assert.equal(run(dir, 2, "--export", "--unknown").error, "unknown_option");
  assert.equal(run(dir, 2, "--manifest").error, "missing_argument");
  writeFileSync(join(dir, "capture.json"), "{");
  assert.equal(run(dir, 2, ...manifest).error, "invalid_manifest");
});

test("reject links and non-regular inputs instead of treating them as missing", t => {
  const dir = sandbox(t);
  symlinkSync("cam-41.part", join(dir, "parts/cam-43.part"));
  assert.equal(run(dir, 2, ...manifest).error, "not_regular_file");
  assert.equal(run(dir, 2, "--input", "parts").error, "not_regular_file");
});

test("dense false markers produce a bounded diagnostic and never open an output", t => {
  const dir = sandbox(t);
  const chunk = readFileSync(join(dir, "parts/cam-41.part"));
  const start = chunk.indexOf(Buffer.from("1f43b675", "hex"));
  assert.ok(start > 0);
  const markers = Buffer.from("1f43b67500".repeat(8192), "hex");
  const path = join(dir, "markers.webm");
  const input = Buffer.concat([chunk.subarray(0, start), markers]);
  writeFileSync(path, input);
  for (const args of [[], ["--keep-prefix"]]) {
    const data = run(dir, 3, "--input", "markers.webm", "--export", "--out-dir", "out", ...args);
    assert.equal(data.error, "report_limit");
    assert.ok(JSON.stringify(data).length < 300);
    assert.equal(data.exported, 0);
    assert.ok(!existsSync(join(dir, "out")));
    assert.deepEqual(readFileSync(path), input);
  }
});
