// Run against the built CLI, in fresh working directories without a fixture fallback.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync,
  readdirSync, rmSync, symlinkSync, truncateSync, writeFileSync } from "node:fs";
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
  assert.equal(data.validation, data.report?.integrity ? "structure_and_checksums" : "structure_only");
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

test("a media write failure rolls back this batch, including the partial header", t => {
  const dir = sandbox(t);
  mkdirSync(join(dir, "out"));
  writeFileSync(join(dir, "out/keep.txt"), "existing");
  // Fail after writing the second header or the first ZIP member.
  // Only affect this child.
  writeFileSync(join(dir, "fail.cjs"), `
    const fs = require("node:fs");
    const write = fs.writeFileSync;
    let calls = 0;
    fs.writeFileSync = (fd, ...args) => {
      if (typeof fd === "number" && ++calls === 4) throw new Error("disk full");
      return write(fd, ...args);
    };
  `);
  for (const args of [[], ["--zip"]]) {
    const result = spawnSync(process.execPath, ["--require", "./fail.cjs", cli,
      "--json", ...manifest, "--export", "--out-dir", "out", ...args], {cwd: dir, encoding: "utf8"});
    assert.equal(result.status, 4, result.stderr || result.stdout);
    const data = JSON.parse(result.stdout);
    assert.equal(data.exported, 0);
    assert.equal(data.error, "write_failed");
    assert.deepEqual(readdirSync(join(dir, "out")), ["keep.txt"]);
  }
  assert.equal(readFileSync(join(dir, "out/keep.txt"), "utf8"), "existing");
});

test("ZIP needs export, usable media and a new destination", t => {
  const dir = sandbox(t);
  const name = join(dir, "webmrescue.zip");
  assert.equal(run(dir, 2, ...manifest, "--zip").error, "export_required");
  assert.ok(!existsSync(name));
  writeFileSync(name, "do not replace");
  const flags = [...manifest, "--export", "--zip"];
  assert.equal(run(dir, 4, ...flags).error, "output_exists");
  assert.equal(readFileSync(name, "utf8"), "do not replace");
  symlinkSync(name, join(dir, "parts/webmrescue.zip"));
  assert.equal(run(dir, 4, ...flags, "--out-dir", "parts").error, "output_exists");
  assert.equal(readFileSync(name, "utf8"), "do not replace");
  writeFileSync(join(dir, "parts/cam-41.part"), "");
  assert.equal(run(dir, 3, ...flags, "--out-dir", "empty").error, "missing_header");
  assert.ok(!existsSync(join(dir, "empty")));
});

test("incompatible WebM header blocks both export paths, including after a gap", t => {
  const dir = sandbox(t);
  const first = join(dir, "parts/cam-41.part");
  const chunk = readFileSync(first);
  const version = chunk.indexOf(Buffer.from("4287810242858102", "hex"));
  assert.equal(version, 28);
  // The writer declares version 2 but now requires a version 3 reader.
  chunk[version + 7] = 3;
  writeFileSync(first, chunk);
  for (const options of [[], ["--zip", "--keep-prefix"]]) {
    const data = run(dir, 3, ...manifest, "--export", "--out-dir", "out", ...options);
    assert.equal(data.error, "invalid_ebml");
    assert.deepEqual(data.report.missing, [43]);
    assert.deepEqual(data.report.segments, []);
    assert.equal(data.exported, 0);
    assert.ok(!existsSync(join(dir, "out")));
    assert.deepEqual(readFileSync(first), chunk);
  }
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

function voyageFolder(t) {
  const dir = sandbox(t);
  const fixture = resolve(import.meta.dirname, "../fixtures/chrome/voyage");
  mkdirSync(join(dir, "chunks"));
  for (const file of readdirSync(join(fixture, "chunks"))) {
    copyFileSync(join(fixture, "chunks", file), join(dir, "chunks", file));
  }
  copyFileSync(join(fixture, "capture.json"), join(dir, "capture.json"));
  const print = () => spawnSync(process.execPath, [cli, ...manifest, "--print-checksummed-manifest"],
    {cwd: dir, encoding: "utf8"});
  const first = print();
  assert.equal(first.status, 0);
  const spec = JSON.parse(first.stdout);
  writeFileSync(join(dir, "checked.json"), first.stdout);
  return {dir, spec, print, trusted: ["--manifest", "checked.json"]};
}

test("pre-transfer checksums isolate an opaque VP8 payload change missed by structural checks", t => {
  const {dir, spec, print, trusted} = voyageFolder(t);
  assert.equal(spec.sha256.length, 16);
  assert.match(spec.sha256[0], /^[a-f0-9]{64}$/);
  const path = join(dir, "chunks", "007.bin");
  const original = readFileSync(path);
  const plain = run(dir, 0, ...manifest).report;
  assert.equal(plain.segments[0].frames, 110);
  assert.deepEqual(run(dir, 0, ...trusted).report.integrity, {checked: 16, mismatched: []});
  const profile = profileJSON(dir, ...trusted);
  assert.equal(profile.whole.frames, 110);
  assert.equal(profile.trials.length, 16);
  assert.equal(profile.trials[12].whole.frames, 86);
  assert.equal(profile.trials[12].prefix.frames, 98);
  const changed = Buffer.from(original);
  changed[Math.floor(changed.length / 2)] ^= 1;
  writeFileSync(path, changed);
  assert.equal(run(dir, 2, ...trusted, "--loss-profile").error, "profile_checksum_mismatch");
  assert.deepEqual(run(dir, 0, ...manifest).report, plain);
  for (const extra of [[], ["--keep-prefix"]]) {
    const id = extra.length;
    const data = run(dir, 0, ...trusted, ...extra, "--export", "--out-dir", "changed" + id);
    assert.deepEqual(data.report.missing, []);
    assert.deepEqual(data.report.integrity, {checked: 16, mismatched:[7]});
    assert.deepEqual(data.report.gaps[0].mismatched, [7]);
    assert.ok(!JSON.stringify(data).includes(spec.sha256[0]));
    writeFileSync(path, "");
    const hole = run(dir, 0, ...manifest, ...extra, "--export", "--out-dir", "hole" + id);
    assert.deepEqual(data.report.segments, hole.report.segments);
    assert.equal(data.exported, 2);
    for (const i of [1, 2]) {
      const name = "recovered-" + i + ".webm";
      assert.deepEqual(readFileSync(join(dir, "changed" + id, name)), readFileSync(join(dir, "hole" + id, name)));
    }
    assert.equal(print().status, 2);
    writeFileSync(path, changed);
  }
  writeFileSync(join(dir, "chunks/000.bin"), "mismatch");
  const blocked = run(dir, 3, ...trusted, "--export", "--out-dir", "refused");
  assert.equal(blocked.error, "header_mismatch");
  assert.deepEqual(blocked.report.integrity.mismatched, [0, 7]);
  assert.equal(existsSync(join(dir, "refused")), false);
  copyFileSync(join(dir, "checked.json"), join(dir, "capture.json"));
  assert.equal(print().status, 2, "must not replace a reference with unchecked digests");
  assert.equal(run(dir, 2, ...trusted, "--print-checksummed-manifest").error, "checksum_options");
});

test("renamed backups repair a missing header and mismatched payload without changing inputs", t => {
  const {dir, trusted, spec} = voyageFolder(t);
  const trace = ["--trace-ms", "3500"];
  const save = ["--export", "--out-dir"];
  const expected = run(dir, 0, ...trusted, ...trace, ...save, "baseline");
  assert.equal(expected.backup, undefined);
  assert.equal(expected.report.segments[0].frames, 110);
  const first = join(dir, "chunks/000.bin");
  const other = join(dir, "chunks/007.bin");
  copyFileSync(first, join(dir, "乱序 copy"));
  copyFileSync(other, join(dir, "not-007"));
  rmSync(first);
  const changed = readFileSync(other);
  changed[changed.length >> 1] ^= 1;
  writeFileSync(other, changed);
  const flags = [...trusted, "--backup", "chunks/001.bin", "--backup", "not-007"];
  const partial = run(dir, 3, ...flags, "--export", "--out-dir", "blocked");
  assert.equal(partial.error, "missing_header");
  assert.deepEqual(partial.backup.unresolved, [0]);
  assert.deepEqual(partial.report.missing, [0]);
  assert.deepEqual(partial.report.integrity.mismatched, []);
  assert.ok(!existsSync(join(dir, "blocked")));
  flags.push("--backup", "乱序 copy", "--backup", "not-007");
  const result = run(dir, 0, ...flags, ...trace, ...save, "fixed");
  const plan = {candidates: 4, used: 2, unresolved: [], fills: [
    {chunk: 0, candidate_index: 2, replaced: false},
    {chunk: 7, candidate_index: 1, replaced: true},
  ]};
  assert.deepEqual(result, {...expected, backup: plan});
  assert.deepEqual(readFileSync(join(dir, "fixed/recovered-1.webm")),
    readFileSync(join(dir, "baseline/recovered-1.webm")));
  const around = run(dir, 0, ...flags, "--around-ms", "3500", "--keep-prefix");
  assert.deepEqual(around.backup, plan);
  assert.equal(around.report.keep_prefix, true);
  const zipped = run(dir, 0, ...flags, ...trace, "--export", "--zip");
  assert.deepEqual(zipped, result);
  const zip = readFileSync(join(dir, "webmrescue.zip"));
  assert.ok(zip.includes(JSON.stringify(zipped) + "\n"));
  for (const secret of ["乱序 copy", "not-007", spec.sha256[0], spec.sha256[7]]) {
    assert.ok(!zip.includes(secret));
  }
  const duplicate = run(dir, 4, ...flags, "--export", "--zip");
  assert.equal(duplicate.error, "output_exists");
  assert.deepEqual(duplicate.backup, plan);
  assert.deepEqual(readFileSync(join(dir, "webmrescue.zip")), zip);
  assert.ok(!existsSync(first));
  assert.deepEqual(readFileSync(other), changed);
});

test("a separately saved manifest can place every renamed backup without a primary folder", t => {
  const {dir, trusted} = voyageFolder(t);
  const original = run(dir, 0, ...trusted);
  mkdirSync(join(dir, "saved"));
  copyFileSync(join(dir, "checked.json"), join(dir, "saved/checked.json"));
  const names = readdirSync(join(dir, "chunks")).sort().reverse();
  const args = names.flatMap(name => ["--backup", "chunks/" + name]);
  const recovered = run(dir, 0, "--manifest", "saved/checked.json", ...args);
  assert.deepEqual(recovered.report, original.report);
  assert.equal(recovered.backup.used, names.length);
  assert.deepEqual(recovered.backup.unresolved, []);
  assert.equal(recovered.backup.fills[0].candidate_index, 15);
  assert.deepEqual(readdirSync(join(dir, "saved")), ["checked.json"]);
});

test("backup matching requires trusted digests, explicit files and a shared byte budget", t => {
  const {dir, trusted} = voyageFolder(t);
  const missing = ["--backup", "nonexistent"];
  for (const opts of [[], ["--input", "clip"], ["--chunks","parts","--range","41:45"],
    [...trusted,"--print-checksummed-manifest"], [...trusted,"--loss-profile"]]) {
    assert.equal(run(dir, 2, ...opts, ...missing).error, "backup_options");
  }
  assert.equal(run(dir, 2, ...manifest, ...missing).error, "sha256_required");
  assert.equal(run(dir, 2, ...trusted, "--backup").error, "missing_argument");
  assert.equal(run(dir, 2, ...trusted, ...missing).error, "file_not_found");
  symlinkSync("chunks/000.bin", join(dir, "link"));
  for (const source of ["link", "chunks"]) {
    assert.equal(run(dir, 2, ...trusted, "--backup", source).error, "not_regular_file");
  }
  const file = join(dir, "extra");
  writeFileSync(file, "");
  truncateSync(file, 256 * 1024 * 1024);
  assert.equal(run(dir, 2, ...trusted, "--backup", "extra").error, "input_too_large");
  writeFileSync(file, "");
  copyFileSync(join(dir, "checked.json"), join(dir, "capture.json"));
  writeFileSync(join(dir, "chunks/000.bin"), "damaged");
  const failed = run(dir, 3, ...trusted, "--backup", "extra");
  assert.equal(failed.error, "header_mismatch");
  assert.deepEqual(failed.backup, {candidates:1, used:0, fills:[], unresolved:[0]});
  assert.match(human(dir, 3, "--backup", "extra"), /核对 1 个备份.*补回 0 片.*摘要不符 1 片/);
});

test("trace at an original millisecond respects numbering and never steps across a gap", t => {
  const dir = sandbox(t);
  assert.equal(run(dir, 0, ...manifest).trace, undefined);
  for (const raw of ["", "1.2", "-1", "1e2", "2147483648", "12345678900", "0xFF"]) {
    const response = run(dir, 2, ...manifest, "--trace-ms", raw, "--export");
    assert.equal(response.error, "invalid_trace_ms");
  }
  assert.equal(run(dir, 2, ...manifest, "--trace-ms", "1", "--trace-ms", "0").error,
    "invalid_trace_ms");
  assert.ok(!existsSync(join(dir, "recovered-1.webm")));
  for (const ms of [1801, 2200, 2999, 4801, 2147483647]) {
    assert.deepEqual(run(dir, 0, ...manifest, "--trace-ms", String(ms)).trace,
      {requested_ms: ms, frame: null});
  }
  const {trace} = run(dir, 0, ...manifest, "--trace-ms", "003150");
  assert.deepEqual(trace, {requested_ms:3150, frame:{
    segment_index:1, pts_ms:3000, key:true,
    source:{first_chunk:45, first_offset:15, last_chunk:45, end_offset:4193, bytes:4178},
  }});
  assert.equal(run(dir, 0, ...manifest, "--trace-ms", "3200").trace.frame.key, false);
});

test("explicit original bounds preserve missing numbers and never replace a manifest", t => {
  const dir = sandbox(t);
  const bare = ["--chunks", "parts", "--range", "41:45"];
  const known = run(dir, 0, ...manifest, "--trace-ms", "3150", "--export", "--out-dir", "known");
  const supplied = run(dir, 0, ...bare, "--trace-ms", "3150", "--export", "--out-dir", "bare");
  assert.deepEqual(supplied, known);
  for (const name of ["recovered-1.webm", "recovered-2.webm"]) {
    assert.ok(readFileSync(join(dir, "known", name)).equals(readFileSync(join(dir, "bare", name))));
  }
  assert.ok(!existsSync(join(dir, "parts/capture.json")));
  const absent = run(dir, 3, "--chunks", "parts", "--range", "40:45", "--export", "--out-dir", "x");
  assert.equal(absent.error, "missing_header");
  assert.deepEqual(absent.report.missing, [40,43]);
  assert.ok(!existsSync(join(dir,"x")));
  const voyage = join(fixture, "../chrome/voyage/chunks");
  const whole = run(dir, 0, "--chunks", voyage, "--range", "0:15").report;
  const tail = run(dir, 0, "--chunks", voyage, "--range", "0:16").report;
  assert.equal(whole.segments[0].frames, 110);
  assert.equal(whole.segments[0].clusters.at(-1).boundary, "eof");
  assert.equal(tail.segments[0].frames, 108);
  assert.deepEqual(tail.missing, [16]);
  assert.equal(tail.gaps[0].discarded[0].reason, "unconfirmed_end");
  writeFileSync(join(dir, "parts/capture.json"), "{bad");
  assert.equal(run(dir, 2, ...bare).error, "manifest_present");
});

test("a bare directory requires one series and cannot silently drop known slots", t => {
  const dir = sandbox(t);
  for (const raw of ["41", "41:", "42:45", "41:44", "-1:45", "41:45:46", "45:41",
    "1e1:46", "41:65577", "41:2147483647"]) {
    assert.equal(run(dir, 2, "--range", raw, "--chunks", "parts").error, "invalid_range");
  }
  const bare = ["--chunks", "parts", "--range", "41:45"];
  assert.equal(run(dir, 2, "--chunks", "parts").error, "range_required");
  assert.equal(run(dir, 2, ...manifest, "--range", "41:45").error, "unexpected_range");
  assert.equal(run(dir, 2, ...bare, "--input", "clip.webm").error, "multiple_inputs");
  assert.equal(run(dir, 2, ...manifest, ...bare).error, "multiple_inputs");
  assert.equal(run(dir, 2, ...bare, "--range", "41:45").error, "invalid_range");
  symlinkSync(join(dir,"parts"), join(dir,"linked"));
  assert.equal(run(dir, 2, "--chunks", "linked", "--range", "41:45").error, "invalid_directory");
  symlinkSync("cam-41.part", join(dir,"parts/cam-43.part"));
  assert.equal(run(dir, 2, ...bare).error, "not_regular_file");
  writeFileSync(join(dir,"parts/mixed-5.bin"), "unrelated");
  assert.equal(run(dir, 2, ...bare).error, "ambiguous_series");
});

function human(cwd, status, ...args) {
  const result = spawnSync(process.execPath, [cli, ...manifest, ...args], { cwd, encoding: "utf8" });
  assert.equal(result.status, status, result.stderr || result.stdout);
  assert.equal(result.stderr, "");
  assert.ok(!result.stdout.includes(cwd));
  return result.stdout;
}

test("human trace reports observed byte ranges and only attributes time inside a known gap", t => {
  const dir = sandbox(t);
  for (const ms of [2000, 2200, 2999]) {
    const text = human(dir, 0, "--trace-ms", String(ms));
    assert.ok(text.includes(ms + " ms 位于跳过的时间窗 [2000 ms, 3000 ms)"));
    assert.match(text, /分片 43 缺失/);
    assert.match(text, /视频簇被截断.*truncated_cluster.*\[42:6375, 42:6725\).*350 字节/);
    assert.match(text, /未识别为完整元素.*unframed_bytes.*\[44:0, 44:900\).*900 字节/);
    assert.doesNotMatch(text, /原始载荷/);
  }
  assert.match(human(dir, 0, "--trace-ms", "3000"), /原始载荷 \[45:15, 45:4193\)/);
  for (const ms of [1801, 4801]) {
    assert.match(human(dir, 0, "--trace-ms", String(ms)), /不在保留的首末帧范围内/);
  }
  writeFileSync(join(dir, "parts/cam-45.part"), "");
  const tail = human(dir, 0, "--trace-ms", "2200");
  assert.doesNotMatch(tail, /位于跳过的时间窗/);
  assert.match(tail, /不在保留的首末帧范围内/);
  assert.deepEqual(readdirSync(dir).sort(), ["capture.json", "parts"]);
});

test("human stop reasons preserve the stable error and suggest a safe next step", t => {
  const dir = sandbox(t);
  const first = join(dir, "parts/cam-41.part");
  writeFileSync(first, "");
  const lost = human(dir, 3, "--export", "--out-dir", "out", "--trace-ms", "3000");
  assert.match(lost, /missing_header.*找回.*首片/);
  assert.doesNotMatch(lost, /结构校验|原始载荷|位于跳过的时间窗/);
  writeFileSync(first, "not a WebM file");
  const invalid = human(dir, 3, "--export", "--zip", "--out-dir", "out");
  assert.match(invalid, /invalid_ebml.*WebM.*录制头/);
  assert.ok(!existsSync(join(dir, "out")));
});

function profileJSON(cwd, ...args) {
  const result = spawnSync(process.execPath, [cli, ...args, "--loss-profile", "--json"],
    { cwd, encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr || result.stdout);
  const doc = JSON.parse(result.stdout);
  assert.deepEqual(Object.keys(doc).sort(), ["loss_profile", "schema_version"]);
  assert.equal(doc.schema_version, 1);
  return doc.loss_profile;
}

test("loss profile preserves prior holes, compares independent omissions and cannot export", t => {
  const dir = sandbox(t);
  const profile = profileJSON(dir, ...manifest);
  assert.deepEqual(profile, profileJSON(dir, "--chunks", "parts", "--range", "41:45"));
  assert.deepEqual(profile.missing, [43]);
  assert.equal(profile.whole.frames, 20);
  assert.deepEqual(profile.trials.map(t => [t.chunk, t.whole.frames]),
    [[41, 0], [42, 15], [44, 15], [45, 10]]);
  for (const trial of profile.trials) {
    const file = join(dir, "parts", "cam-" + trial.chunk + ".part");
    const bytes = readFileSync(file);
    writeFileSync(file, "");
    for (const [result, flags] of [[trial.whole, []], [trial.prefix, ["--keep-prefix"]]]) {
      const {report} = run(dir, trial.chunk === 41 ? 3 : 0, ...manifest, ...flags);
      assert.equal(result.segments, report.segments.length);
      assert.equal(result.frames, report.segments.reduce((n, s) => n + s.frames, 0));
      assert.equal(result.error, report.error);
    }
    writeFileSync(file, bytes);
  }
  for (const args of [["--export"], ["--keep-prefix"], ["--trace-ms", "0"],
    ["--print-checksummed-manifest"]]) {
    assert.equal(run(dir, 2, ...manifest, "--loss-profile", ...args).error, "profile_options");
  }
  assert.deepEqual(readdirSync(dir).sort(), ["capture.json", "parts"]);
});

test("around-ms reports strict neighbors across gaps and never silently fills a timestamp", t => {
  const dir = sandbox(t);
  const read = time => run(dir, 0, ...manifest, "--around-ms", String(time));
  const gap = read(2200);
  assert.equal(gap.requested_ms, 2200);
  assert.equal(gap.exported, 0);
  assert.equal(gap.frame_window.exact, undefined);
  const {before, after} = gap.frame_window;
  assert.deepEqual(before, {segment_index:0, pts_ms:1800, key:false, source:{
    first_chunk:42, first_offset:5931, last_chunk:42, end_offset:6375, bytes:444}});
  assert.deepEqual(after, {segment_index:1, pts_ms:3000, key:true, source:{
    first_chunk:45, first_offset:15, last_chunk:45, end_offset:4193, bytes:4178}});
  const next = read(3000).frame_window;
  assert.deepEqual(next.before, before);
  assert.deepEqual(next.exact, after);
  assert.equal(next.after.pts_ms, 3200);
  assert.deepEqual(read(3150).frame_window, {before:after, after:next.after});
  assert.equal(read(0).frame_window.before, undefined);
  assert.equal(read(2147483647).frame_window.before.pts_ms, 4800);
  assert.match(human(dir, 0, "--around-ms", "2200"), /1800 ms.*预测帧[^]*无对应保留帧[^]*3000 ms.*关键帧[^]*不同片段/);
  for (const arg of ["-1", "1.5", "", "2147483648"]) {
    assert.equal(run(dir, 2, ...manifest, "--around-ms", arg).error, "invalid_around_ms");
  }
  for (const args of [["--export"], ["--trace-ms","0"], ["--print-checksummed-manifest"], ["--loss-profile"]]) {
    assert.equal(run(dir, 2, ...manifest, "--around-ms", "3", ...args).error, "around_options");
  }
  assert.equal(run(dir, 2, ...manifest, "--around-ms", "0", "--around-ms","1").error, "invalid_around_ms");
  writeFileSync(join(dir, "parts/cam-41.part"), "");
  assert.equal(run(dir, 3, ...manifest, "--around-ms", "0").frame_window, undefined);
  assert.deepEqual(readdirSync(dir).sort(), ["capture.json", "parts"]);
});
