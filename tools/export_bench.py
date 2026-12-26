"""Optional, local-only measurement of peak CLI RSS on one synthetic VP8 file."""

from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
from statistics import median
import subprocess
import tempfile

from browser_check import CLI
from compare import packets


def benchmark(tmp, baseline):
    source = tmp / "capture.webm"
    subprocess.run([
        "ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i",
        "testsrc2=size=1280x720:rate=30:duration=40", "-c:v", "libvpx",
        "-b:v", "16M", "-g", "60", "-auto-alt-ref", "0", "-lag-in-frames", "0",
        "-threads", "4", "-deadline", "realtime", "-cpu-used", "5",
        "-cluster_time_limit", "1000", "-cluster_size_limit", "10000000",
        "-an", source,
    ], check=True)
    probe = tmp / "peak.cjs"
    probe.write_text('process.once("exit", () => console.error(process.resourceUsage().maxRSS));\n')
    expected = packets(source)
    assert len(expected) == 1200
    print(f"{source.stat().st_size:,} bytes, {len(expected)} frames")
    programs = {"current": CLI}
    if baseline:
        programs["baseline"] = baseline
    samples = {name: [] for name in programs}
    previous = None
    for trial in range(5):
        # Alternate order. Each measurement uses a fresh Node process. The
        # parent, encoder, independent reader and decoder are not measured.
        for name in list(programs)[::1 if trial % 2 == 0 else -1]:
            out = tmp / f"{name}-{trial}"
            result = subprocess.run([
                "node", "--require", probe, programs[name],
                "--input", source, "--json", "--export", "--out-dir", out,
            ], capture_output=True, check=True)
            samples[name].append(int(result.stderr))
            data = json.loads(result.stdout)
            assert data["exported"] == 1 and data["report"]["segments"][0]["frames"] == 1200
            file = out / "recovered-1.webm"
            signature = (result.stdout, sha256(file.read_bytes()).digest())
            if previous is None:
                assert packets(file) == expected
                subprocess.run([
                    "ffmpeg", "-nostdin", "-v", "error", "-xerror", "-c:v", "libvpx",
                    "-i", file, "-f", "null", "-",
                ], check=True)
            else:
                assert previous == signature, "report or output changed"
            previous = signature
            file.unlink()
    for name, values in samples.items():
        print(f"{name}: {values} KiB, median {median(values)/1024:.1f} MiB")
    if baseline:
        print(f"peak RSS change: {median(samples['current'])/median(samples['baseline']) - 1:+.1%}")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without disabling assertions")
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, help="built CLI .js for comparison")
    with tempfile.TemporaryDirectory() as work:
        benchmark(Path(work), parser.parse_args().baseline)
