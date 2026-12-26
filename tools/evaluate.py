"""Compare conservative extraction with FFmpeg stream copy on identical damaged inputs."""

import argparse
from collections import Counter
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import platform
import subprocess
import sys
import tempfile

from browser_check import CLI, ROOT, check_case, reference
from compare import packets


def joined(work, strict):
    """Keep source PTS. No resynthesis or transcoding in either baseline."""
    source = work / "joined.webm"
    if not source.exists():
        source.write_bytes(b"".join(p.read_bytes() for p in sorted((work / "chunks").glob("*.bin"))))
    output = work / ("discard.webm" if strict else "copy.webm")
    result = subprocess.run([
        "ffmpeg", "-nostdin", "-v", "error", "-copyts",
        *(["-fflags", "+discardcorrupt"] if strict else []),
        "-i", str(source), "-map", "0:v:0", "-c:v", "copy", str(output),
    ], capture_output=True)
    if result.returncode:
        return [], "remux_failed"
    try:
        items = packets(output)
    except (subprocess.CalledProcessError, ValueError, KeyError):
        return [], "probe_failed"
    if not items:
        return [], "empty"
    decode = subprocess.run([
        "ffmpeg", "-nostdin", "-v", "error", "-xerror", "-i", str(output), "-f", "null", "-",
    ], capture_output=True)
    return items, "decode_failed" if decode.returncode else "decoded"


def measure(name, loss, work, original, verified, with_prefix):
    """Count matches as multisets, so repeated packets never earn extra credit."""
    known = Counter(original)
    target = Counter(verified)
    assert target <= Counter(with_prefix) <= known
    row = {"capture": name, "missing": loss, "source": len(original),
           "verified": len(verified), "prefix_verified": len(with_prefix)}
    for mode in ["copy", "discard"]:
        frames, status = joined(work, mode == "discard")
        result = Counter(frames)
        matched = result & known
        row[mode] = {
            "status": status,
            "matched": matched.total(),
            "unexpected": (result - matched).total(),
            "outside_complete_clusters": (matched - target).total(),
            "missed_complete_packets": (target - result).total(),
        }
    return row


def cases(root):
    # The original regression fixture intentionally lacks file 002.
    fixture = ROOT / "fixtures"
    work = root / "original"
    work.mkdir()
    (work / "chunks").mkdir()
    for path in (fixture / "chunks").glob("*.bin"):
        (work / "chunks" / path.name).write_bytes(path.read_bytes())
    (work / "capture.json").write_bytes((fixture / "capture.json").read_bytes())
    subprocess.run(["node", str(CLI), "--manifest", "capture.json", "--export"],
                   cwd=work, check=True, stdout=subprocess.DEVNULL)
    original = packets(fixture / "complete.webm")
    retained = []
    for i in [1, 2]:
        output = work / f"recovered-{i}.webm"
        subprocess.run(["ffmpeg", "-v", "error", "-xerror", "-i", str(output),
                        "-f", "null", "-"], check=True)
        retained.extend(packets(output))
    assert retained == original[:10] + original[15:]
    # The baseline capture uses finite clusters. The flag must be a no-op.
    subprocess.run(["node", str(CLI), "--manifest", "capture.json", "--keep-prefix",
                    "--export", "--out-dir", "prefix"], cwd=work, check=True, stdout=subprocess.DEVNULL)
    assert sorted(p.name for p in (work / "prefix").iterdir()) == ["recovered-1.webm", "recovered-2.webm"]
    for path in (work / "prefix").iterdir():
        assert path.read_bytes() == (work / path.name).read_bytes()
    yield measure("original", 2, work, original, retained, retained)
    for name in ["opaque", "alpha", "voyage"]:
        folder = fixture / "chrome" / name
        control = reference(folder, root / (name + ".webm"))
        original = [p for _, _, frames in control[3] for p in frames]
        for index in [None, *range(len(control[0]))]:
            work = root / f"{name}-{index}"
            retained = check_case(folder, work, control, index)
            plus = check_case(folder, root / f"{name}-{index}-prefix", control, index, True)
            yield measure(name, index, work, original, retained, plus)


def totals(rows):
    summary = {"cases": len(rows), "verified": sum(r["verified"] for r in rows),
               "prefix_verified": sum(r["prefix_verified"] for r in rows),
               "prefix_improved_cases": sum(r["prefix_verified"] > r["verified"] for r in rows),
               "no_output": sum(not r["verified"] for r in rows)}
    for mode in ["copy", "discard"]:
        stats = [r[mode] for r in rows]
        summary[mode] = {key: sum(s[key] for s in stats) for key in (
            "matched", "unexpected", "outside_complete_clusters", "missed_complete_packets")}
        summary[mode]["status"] = dict(Counter(s["status"] for s in stats))
        summary[mode]["cases_with_unexpected_packets"] = sum(s["unexpected"] > 0 for s in stats)
    return summary


def main():
    if not __debug__:
        sys.exit("Assertions are required")
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--json", action="store_true", help="Include every scenario")
    options = args.parse_args()
    with tempfile.TemporaryDirectory() as tmp, redirect_stdout(io.StringIO()):
        records = list(cases(Path(tmp)))
    output = {
        "platform": platform.system() + " " + platform.machine(),
        "ffmpeg": subprocess.check_output(["ffmpeg", "-version"], text=True).split()[2],
        "single_loss": totals([r for r in records if r["missing"] is not None]),
        "intact": totals([r for r in records if r["missing"] is None]),
    }
    if options.json:
        output["cases"] = records
    print(json.dumps(output, indent=2))


if __name__ == "__main__":
    main()
