"""Optional local measurement of peak CLI RSS on synthetic VP8 recordings."""

from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
from statistics import median
import subprocess
import tempfile

from browser_check import CLI
from compare import packets


def benchmark(tmp, baseline, fragmented):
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
    if not fragmented:
        measure(tmp, programs, probe, ["--input", source], expected, [])
        return
    # Split by byte count, independently of WebM element boundaries.
    raw = source.read_bytes()
    parts = tmp / "chunks"
    parts.mkdir()
    cuts = [len(raw) * i // 64 for i in range(65)]
    for i, (a, b) in enumerate(zip(cuts, cuts[1:])):
        (parts / f"{i:03}.bin").write_bytes(raw[a:b])
    for missing in ([], [25, 41]):
        for slot in missing:
            (parts / f"{slot:03}.bin").unlink()
        print(f"64 chunks, missing {missing}")
        measure(tmp / f"gaps-{len(missing)}", programs, probe,
                ["--chunks", parts, "--range", "0:63"], expected, missing, raw, cuts)


def verify_outputs(files, segments, expected, missing, raw, cuts):
    positions = {packet: i for i, packet in enumerate(expected)}
    kept = []
    for file, segment in zip(files, segments, strict=True):
        if cuts is not None:
            span = segment["source"]
            first, last = span["first_chunk"], span["last_chunk"]
            assert not any(first <= slot <= last for slot in missing)
            a = cuts[first] + span["first_offset"]
            b = cuts[last] + span["end_offset"]
            assert cuts[first] <= a < cuts[first + 1] and cuts[last] < b <= cuts[last + 1]
            assert b - a == span["bytes"] > 0 and file.read_bytes().endswith(raw[a:b])
        frames = [positions[p] for p in packets(file)]
        assert len(frames) == segment["frames"] > 0
        assert frames == list(range(frames[0], frames[-1] + 1))
        kept.extend(frames)
        subprocess.run([
            "ffmpeg", "-nostdin", "-v", "error", "-xerror", "-c:v", "libvpx",
            "-i", file, "-f", "null", "-",
        ], check=True)
    assert kept == sorted(set(kept))
    if not missing:
        assert kept == list(range(len(expected)))
    print(f"matched packets: {len(kept)}, segments: {len(segments)}")


def measure(tmp, programs, probe, inputs, expected, missing, raw=None, cuts=None):
    samples = {name: [] for name in programs}
    previous = None
    for trial in range(5):
        # Alternate order. Each measurement uses a fresh Node process. The
        # parent, encoder, independent reader and decoder are not measured.
        for name in list(programs)[::1 if trial % 2 == 0 else -1]:
            out = tmp / f"{name}-{trial}"
            result = subprocess.run([
                "node", "--require", probe, programs[name],
                *inputs, "--json", "--export", "--out-dir", out,
            ], capture_output=True, check=True)
            samples[name].append(int(result.stderr))
            data = json.loads(result.stdout)
            assert data["report"]["missing"] == missing
            segments = data["report"]["segments"]
            assert data["exported"] == len(segments) == 1 + len(missing)
            files = [out / f"recovered-{i+1}.webm" for i in range(len(segments))]
            signature = (result.stdout, [sha256(f.read_bytes()).digest() for f in files])
            if previous is None:
                verify_outputs(files, segments, expected, missing, raw, cuts)
            else:
                assert previous == signature, "report or output changed"
            previous = signature
            for file in files:
                file.unlink()
    for name, values in samples.items():
        print(f"{name}: {values} KiB, median {median(values)/1024:.1f} MiB")
    if "baseline" in programs:
        print(f"peak RSS change: {median(samples['current'])/median(samples['baseline']) - 1:+.1%}")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without disabling assertions")
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, help="built CLI .js for comparison")
    parser.add_argument("--fragmented", action="store_true",
                        help="split into 64 files, then remove chunks 25 and 41")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as work:
        benchmark(Path(work), args.baseline, args.fragmented)
