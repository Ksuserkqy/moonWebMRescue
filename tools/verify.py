"""One local/CI acceptance entry point. Never export into the working tree."""

from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
import tempfile

from compare import compare, packets

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "_build/js/release/build/webmrescue.js"


def run(*args, **kw):
    print("+", *args, flush=True)
    return subprocess.run(args, cwd=ROOT, check=True, text=True, **kw)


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


def main():
    if not __debug__:
        sys.exit("Do not disable assertions when running the validation suite")
    run("moon", "version", "--all")
    run("node", "--version")
    version = run("ffmpeg", "-version", capture_output=True).stdout.splitlines()[0]
    print(version, flush=True)
    run("moon", "fmt", "--check")
    run("moon", "check", "--deny-warn")
    run("moon", "test", "--deny-warn")
    for target in ["native", "wasm", "wasm-gc"]:
        run("moon", "test", "rescue", "opus", "examples/trace", "--target", target, "--deny-warn")
    run("moon", "run", ".")
    run("moon", "run", "examples/trace")
    run("moon", "build", "--target", "js", "--release")
    run("node", "--test", "tools/cli.test.mjs", "tools/decode.test.mjs")
    run(sys.executable, "tools/opus_check.py")
    run("node", "tools/build-demo.mjs")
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
    verify_frame_sources()
    # Includes the complete Chrome loss matrix and independent FFmpeg baselines.
    run(sys.executable, "tools/evaluate.py")
    run(sys.executable, "tools/av_check.py")
    run(sys.executable, "tools/gap_matrix.py")
    print("PASS  MoonBit × 4 targets · CLI · libopus · 20 reference packets · 54 video + 21 A/V Chrome scenarios · 279 slot masks × 2 modes")


if __name__ == "__main__":
    main()
