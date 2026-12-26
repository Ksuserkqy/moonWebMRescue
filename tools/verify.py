"""One local/CI acceptance entry point. Never export into the working tree."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile

from compare import compare

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "_build/js/release/build/webmrescue.js"


def run(*args, **kw):
    print("+", *args, flush=True)
    return subprocess.run(args, cwd=ROOT, check=True, text=True, **kw)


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
    # Includes the complete Chrome loss matrix and independent FFmpeg baselines.
    run(sys.executable, "tools/evaluate.py")
    run(sys.executable, "tools/av_check.py")
    print("PASS  MoonBit × 4 targets · CLI · libopus · 20 reference packets · 54 video + 21 A/V Chrome scenarios")


if __name__ == "__main__":
    main()
