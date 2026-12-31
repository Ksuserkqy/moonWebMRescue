"""One local/CI acceptance entry point. Never export into the working tree."""

from argparse import ArgumentParser
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

from compare import compare, packets

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "_build/js/release/build/webmrescue.js"


def run(*args, **kw):
    print("+", *args, flush=True)
    return subprocess.run(args, cwd=ROOT, check=True, text=True, **kw)


def supported_compiler(version):
    """Check the compiler, whose version is independent of the moon build tool."""
    tag = version.partition(" ")[0].partition("+")[0]
    match = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)(?:-([\w.-]+))?", tag)
    if match is None:
        return False
    number = tuple(map(int, match.groups()[:3]))
    stage = match[4]
    if number != (1, 0, 0):
        return number > (1, 0, 0)
    if stage is None:
        return True
    candidate = re.fullmatch(r"rc\.?([1-9]\d*)", stage)
    return candidate is not None and int(candidate[1]) >= 3


def check_toolchain():
    raw = run("moon", "version", "--all", "--json", capture_output=True).stdout
    tools = {tool["name"]: tool["version"] for tool in json.loads(raw)["items"]}
    for name, version in tools.items():
        print(name, version.removeprefix(name + " "), flush=True)
    if not supported_compiler(tools.get("moonc", "")):
        sys.exit("WebMRescue requires moonc >= 1.0.0-rc3. Run moon upgrade and check moon version --all.")


def verify_frame_sources():
    """Only ffprobe sees the control. The CLI reads numbered chunks."""
    control = packets(ROOT / "fixtures/complete.webm")
    slots = {i: (ROOT / "fixtures/chunks" / f"{i:03}.bin").read_bytes()
             for i in [0, 1, 3, 4]}
    for i, (pts, digest) in enumerate(control):
        ms = int(Decimal(pts) * 1000)
        result = subprocess.run(["node", CLI, "--json", "--trace-ms", str(ms)],
                                cwd=ROOT, check=True, text=True, capture_output=True)
        trace = json.loads(result.stdout)["trace"]
        assert trace["requested_ms"] == ms
        frame = trace["frame"]
        if 10 <= i < 15:
            assert frame is None
            continue
        assert frame["pts_ms"] == ms
        assert frame["segment_index"] == (0 if i < 10 else 1)
        span = frame["source"]
        raw = bytearray()
        for j in range(span["first_chunk"], span["last_chunk"] + 1):
            data = slots[j]
            start = span["first_offset"] if j == span["first_chunk"] else 0
            end = span["end_offset"] if j == span["last_chunk"] else len(data)
            assert 0 <= start < end <= len(data)
            raw.extend(data[start:end])
        assert len(raw) == span["bytes"]
        assert "SHA256:" + sha256(raw).hexdigest() == digest
    print("PASS  Frame source replay · 20 original payloads · 5 gap queries", flush=True)


def verify_visible_frames(directory):
    """A real VP8 key packet can decode without producing a picture."""
    def counts(path):
        raw = subprocess.check_output([
            "ffprobe", "-v", "error", "-select_streams", "v:0", "-count_frames",
            "-count_packets", "-show_entries", "stream=nb_read_frames,nb_read_packets",
            "-of", "json", str(path),
        ])
        video = json.loads(raw)["streams"][0]
        return int(video["nb_read_packets"]), int(video["nb_read_frames"])

    source = ROOT / "fixtures"
    # Work on copies of the observed slots. The gap at 002 remains.
    trial = directory / "visibility"
    (trial / "chunks").mkdir(parents=True)
    for n in [0, 1, 3, 4]:
        shutil.copyfile(source / f"chunks/{n:03}.bin", trial / f"chunks/{n:03}.bin")
    manifest = trial / "capture.json"
    shutil.copyfile(source / "capture.json", manifest)
    part = trial / "chunks/004.bin"
    slot = part.read_bytes()
    assert slot[14:16] == b"\x80\x90"
    original = directory / "recovered-2.webm"
    assert counts(original) == (10, 10)
    movie = bytearray(original.read_bytes())
    # Isolate the display flag in a decodable control, without using this
    # control as input to the recovery algorithm.
    assert movie.count(slot[15:4193]) == 1
    movie[movie.index(slot[15:4193])] ^= 0x10
    hidden = trial / "hidden.webm"
    hidden.write_bytes(movie)
    assert counts(hidden) == (10, 9)
    for index, mask in [(15, 0x10), (14, 0x08)]:
        data = bytearray(slot)
        data[index] ^= mask
        part.write_bytes(data)
        dest = trial / str(index)
        raw = run("node", CLI, "--manifest", manifest, "--trace-ms", "3000",
                  "--json", "--export", "--out-dir", dest, stdout=subprocess.PIPE)
        result = json.loads(raw.stdout)
        report = result["report"]
        assert [(s["start_ms"], s["frames"]) for s in report["segments"]] == [(0, 10), (4000, 5)]
        assert result["trace"]["frame"] is None
        assert any(d["reason"] == "unsupported_invisible" for d in report["gaps"][0]["discarded"])
        assert counts(dest / "recovered-2.webm") == (5, 5)
        assert packets(dest / "recovered-2.webm") == packets(original)[5:]
    print("PASS  Invisible VP8 · 10 packets / 9 pictures · restart at 4000 ms", flush=True)


def verify_shifted_av_boundaries():
    """Exercise the fresh-capture path deterministically without a real-time clock in CI."""
    source = ROOT / "fixtures/chrome/av"
    manifest = json.loads((source / "capture.json").read_text(encoding="utf-8"))
    parts = [(source / "chunks" / f"{i:03}.bin").read_bytes()
             for i in range(manifest["expected_count"])]
    block = parts[10]
    mid = len(block) // 2
    parts[10:11] = [block[:mid], block[mid:]]
    assert len(parts) == 21
    manifest["expected_count"] = len(parts)
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        (folder / "chunks").mkdir()
        (folder / "capture.json").write_text(json.dumps(manifest), encoding="utf-8")
        for index, part in enumerate(parts):
            (folder / "chunks" / f"{index:03}.bin").write_bytes(part)
        run(sys.executable, "tools/av_check.py", tmp)


def verify_portable():
    """Build and run the public examples without codecs or browser dependencies."""
    check_toolchain()
    run("node", "--version")
    run("moon", "fmt", "--check")
    run("moon", "check", "--target", "all", "--deny-warn")
    for flags in ([], ["--release"]):
        run("moon", "test", "--target", "all", "--deny-warn", *flags)
    run("moon", "build", "--target", "js", "--release")
    run("moon", "run", ".")
    run("moon", "run", "examples/trace", "--target", "wasm-gc")
    raw = run("node", CLI, "--json", "--trace-ms", "3150", stdout=subprocess.PIPE)
    result = json.loads(raw.stdout)
    report = result["report"]
    assert result["exported"] == 0 and report["missing"] == [2]
    assert [(s["start_ms"], s["frames"]) for s in report["segments"]] == [(0, 10), (3000, 10)]
    assert [(g["start_ms"], g["resume_ms"]) for g in report["gaps"]] == [(2000, 3000)]
    frame = result["trace"]["frame"]
    assert frame["pts_ms"] == 3000 and frame["key"] and frame["segment_index"] == 1
    assert frame["source"] == dict(first_chunk=4, first_offset=15, last_chunk=4,
                                   end_offset=4193, bytes=4178)
    print("PASS  Debug + release, 4 targets, missing 2, 10 + 10 frames, 3150 ms -> 004[15:4193]",
          flush=True)


def main():
    if not __debug__:
        sys.exit("Do not disable assertions when running the validation suite")
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--quick", action="store_true",
                        help="run both build modes and verify the sample without FFmpeg or libopus")
    args = parser.parse_args()
    verify_portable()
    if args.quick:
        return
    version = run("ffmpeg", "-version", capture_output=True).stdout.splitlines()[0]
    print(version, flush=True)
    run("node", "--test", "tools/cli.test.mjs", "tools/decode.test.mjs", "tools/picture.test.mjs")
    run(sys.executable, "tools/opus_check.py")
    run("node", "tools/build-demo.mjs")
    run("node", "tools/frame_check.mjs")
    with tempfile.TemporaryDirectory() as tmp:
        result = run("node", CLI, "--json", "--export", "--out-dir", tmp,
                     stdout=subprocess.PIPE)
        summary = json.loads(result.stdout)
        report = summary["report"]
        assert summary["exported"] == 2
        assert report["missing"] == [2]
        assert [s["frames"] for s in report["segments"]] == [10, 10]
        assert [(g["start_ms"], g["resume_ms"]) for g in report["gaps"]] == [(2000, 3000)]
        compare(Path(tmp))
        verify_visible_frames(Path(tmp))
    verify_frame_sources()
    run(sys.executable, "tools/continuation_check.py")
    run(sys.executable, "tools/archive_check.py")
    # Includes the complete Chrome loss matrix and independent FFmpeg baselines.
    run(sys.executable, "tools/evaluate.py")
    run(sys.executable, "tools/av_check.py")
    run(sys.executable, "tools/startup_check.py")
    run(sys.executable, "tools/audio_gap_check.py")
    verify_shifted_av_boundaries()
    run(sys.executable, "tools/gap_matrix.py")
    print("PASS  MoonBit × 4 targets · CLI · libopus · 20 reference packets · "
          "13 inter-Cluster + 54 video + 21 A/V + 8 delayed Opus + 6 audio gaps + 22 re-split scenarios · 279 slot masks × 2 modes")


if __name__ == "__main__":
    main()
