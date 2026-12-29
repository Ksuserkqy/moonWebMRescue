"""Package the tested Node CLI and offline HTML. Never publish or modify tags."""

from argparse import ArgumentParser
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from archive_check import check_zip
from browser_check import CLI, ROOT
from compare import packets


def cli_archive(folder):
    core = Path(os.getenv("MOON_HOME") or Path.home() / ".moon") / "lib/core"
    # Only ship the four surviving slots. Exclude reference media and local files.
    files = {
        "webmrescue.js": CLI,
        "README.md": ROOT / "docs/cli.md",
        "LICENSE": ROOT / "LICENSE",
        "moonbit-core/LICENSE": core / "LICENSE",
        "moonbit-core/NOTICE": core / "NOTICE",
        "fixtures/capture.json": ROOT / "fixtures/capture.json",
    }
    for slot in (0, 1, 3, 4):
        name = f"fixtures/chunks/{slot:03}.bin"
        files[name] = ROOT / name
    raw = BytesIO()
    with ZipFile(raw, "w") as archive:
        for name, source in files.items():
            info = ZipInfo(f"{folder}/{name}")  # Fixed timestamp and permissions.
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, source.read_bytes(), ZIP_DEFLATED, compresslevel=9)
    return raw.getvalue()


def test_cli(raw, folder, tmp):
    with ZipFile(BytesIO(raw)) as archive:
        assert archive.testzip() is None
        archive.extractall(tmp)
    cwd = tmp / folder

    def run(*args):
        return subprocess.check_output(["node", "webmrescue.js", *args], cwd=cwd)

    test_voyage(run, tmp)
    window = json.loads(run("--around-ms", "2200", "--json"))["frame_window"]
    assert set(window) == {"before", "after"}
    assert (window["before"]["pts_ms"], window["after"]["pts_ms"]) == (1800, 3000)
    assert window["before"]["source"]["last_chunk"] == 1
    assert window["after"]["source"]["first_chunk"] == 4
    profile = json.loads(run("--loss-profile", "--json"))["loss_profile"]
    assert profile["missing"] == [2]
    assert [(t["chunk"], t["whole"]["frames"]) for t in profile["trials"]] == [
        (0, 0), (1, 15), (3, 15), (4, 10)]
    args = ["--trace-ms", "3150", "--json"]
    sample = json.loads(run(*args))
    assert sample["report"]["missing"] == [2]
    assert [s["frames"] for s in sample["report"]["segments"]] == [10, 10]
    assert sample["trace"]["frame"]["pts_ms"] == 3000
    assert json.loads(run("--trace-ms", "2200", "--json"))["trace"]["frame"] is None
    message = run("--trace-ms", "2200").decode("utf-8")
    assert "2200 ms 位于跳过的时间窗 [2000 ms, 3000 ms)" in message
    assert "[1:6375, 1:6725)" in message and "[3:0, 3:900)" in message
    numbered = ["--chunks", "fixtures/chunks", "--range", "0:4"]
    assert json.loads(run(*numbered, *args)) == sample
    files = tmp / "files"
    summary = run(*args, "--export", "--out-dir", files)
    bundle = tmp / "bundle"
    assert run(*numbered, *args, "--export", "--zip", "--out-dir", bundle) == summary
    assert check_zip((bundle / "webmrescue.zip").read_bytes(), summary, files) == 2
    control = packets(ROOT / "fixtures/complete.webm")
    assert len(control) == 25
    for i, expected in enumerate((control[:10], control[15:]), 1):
        video = files / f"recovered-{i}.webm"
        assert packets(video) == expected
        subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-xerror",
                        "-i", video, "-f", "null", "-"], check=True)


def decoded_frames(path):
    """Match both original packet identity and independently decoded pixels."""
    hashes = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-xerror", "-i", path,
        "-map", "0:v:0", "-fps_mode", "passthrough", "-f", "framehash",
        "-hash", "sha256", "-",
    ], text=True)
    pixels = [line.rsplit(",", 1)[1].strip() for line in hashes.splitlines()
              if line and not line.startswith("#")]
    encoded = packets(path)
    assert len(encoded) == len(pixels)
    return [(pts, payload, image) for (pts, payload), image in zip(encoded, pixels)]


def test_backups(run, tmp, slots, original):
    """Recreate the online cache independently, with arbitrary names."""
    work = tmp / "recording"
    parts = work / "parts"
    parts.mkdir(parents=True)
    manifest = work / "capture.json"
    spec = {"mime": "video/webm", "directory": "parts", "pattern": "NNN.bin",
            "sequence_base": 0, "expected_count": len(slots),
            "sha256": [sha256(slot.read_bytes()).hexdigest() for slot in slots]}
    manifest.write_text(json.dumps(spec), encoding="utf-8")
    for i, slot in enumerate(slots):
        if i != 7:
            (parts / slot.name).write_bytes(slot.read_bytes())

    args = ["--manifest", manifest, "--trace-ms", "3352", "--json"]
    before = json.loads(run(*args))
    assert before["trace"]["frame"] is None
    assert [s["frames"] for s in before["report"]["segments"]] == [48, 50]
    for n, i in enumerate((7, 3, 0, 7)):
        data = bytearray(slots[i].read_bytes())
        if n == 0:
            data[len(data) // 2] ^= 1
        candidate = tmp / f"candidate-{n}"
        candidate.write_bytes(data)
        args.extend(["--backup", candidate])
    out = tmp / "restored"
    after = json.loads(run(*args, "--export", "--out-dir", out))
    assert after["backup"] == {"candidates": 4, "used": 1, "unresolved": [],
                               "fills": [{"chunk": 7, "candidate_index": 3, "replaced": False}]}
    assert after["trace"]["frame"]["pts_ms"] == 3352
    assert after["exported"] == 1 and not after["report"]["gaps"]
    assert decoded_frames(out / "recovered-1.webm") == original
    assert not (parts / slots[7].name).exists()
    print("Backup 07: 98 -> 110 frames, verified all timestamps, payloads and decoded pixels")


def test_voyage(run, tmp):
    """Reproduce the demo's largest gain with the unpacked CLI."""
    sample = ROOT / "fixtures/chrome/voyage"
    profile = json.loads(run("--manifest", sample / "capture.json",
                             "--loss-profile", "--json"))["loss_profile"]
    best = max(profile["trials"], key=lambda t: t["prefix"]["frames"] - t["whole"]["frames"])
    assert all(best[p].get("error") is None for p in ("whole", "prefix"))
    assert (best["chunk"], best["whole"]["frames"], best["prefix"]["frames"]) == (12, 86, 98)
    chunks = tmp / "survivors"
    chunks.mkdir()
    slots = [sample / "chunks" / f"{i:03}.bin" for i in range(16)]
    for i, slot in enumerate(slots):
        if i != 12:
            (chunks / slot.name).write_bytes(slot.read_bytes())

    # Only FFmpeg and ffprobe see the complete reference.
    source = tmp / "control.webm"
    source.write_bytes(b"".join(slot.read_bytes() for slot in slots))
    original = decoded_frames(source)
    assert len(original) == len({pts for pts, _, _ in original}) == 110

    test_backups(run, tmp, slots, original)

    def verify(policy, *flags):
        out = tmp / policy
        result = json.loads(run("--chunks", chunks, "--range", "0:15", "--json",
                                "--trace-ms", "5022", "--export", "--out-dir", out, *flags))
        assert result["report"]["missing"] == [12]
        frame = result["trace"]["frame"]
        assert (frame["pts_ms"] if frame else None) == (5022 if policy == "prefix" else None)
        if frame:
            assert frame["key"] and frame["source"] == dict(
                first_chunk=10, first_offset=22350, last_chunk=10, end_offset=47276, bytes=24926)
        retained = []
        for i, segment in enumerate(result["report"]["segments"], 1):
            actual = decoded_frames(out / f"recovered-{i}.webm")
            assert len(actual) == segment["frames"]
            retained.extend(actual)
        assert len(retained) == best[policy]["frames"]
        assert retained == [f for f in original if f in retained]
        return retained

    whole = verify("whole")
    prefix = verify("prefix", "--keep-prefix")
    added = [f[0] for f in prefix if f not in whole]
    assert (len(added), added[0], added[-1]) == (12, "5.022000", "5.789000")
    print("Voyage missing 12: verified timestamps, payloads and pixels for 86 and 98 frames")


def package(out):
    mod = (ROOT / "moon.mod").read_text(encoding="utf-8")
    version, = re.findall(r'^version\s*=\s*"(\d+\.\d+\.\d+)"\s*$', mod, re.M)
    prefix = f"WebMRescue-v{version}"
    name = f"{prefix}-cli"
    cli = cli_archive(name)
    html = (ROOT / "_build/webmrescue.html").read_bytes()
    assert all(f'"{key}":['.encode() in html for key in ("voyage", "av", "late", "alpha"))
    with tempfile.TemporaryDirectory() as tmp:
        test_cli(cli, name, Path(tmp))
    files = {f"{name}.zip": cli, f"{prefix}-offline.html": html}
    sums = "".join(f"{sha256(data).hexdigest()}  {file}\n" for file, data in files.items())
    out.mkdir(parents=True, exist_ok=False)
    for file, data in files.items():
        (out / file).write_bytes(data)
    (out / "SHA256SUMS.txt").write_bytes(sums.encode("ascii"))
    print(sums, end="")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run with assertions enabled")
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new directory for the three release assets")
    package(parser.parse_args().output)
