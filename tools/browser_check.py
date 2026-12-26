"""Independent oracle for Chrome's one-keyframe-per-Cluster Canvas captures."""

import argparse
import itertools
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from compare import packets

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "_build/js/release/build/webmrescue.js"
MARKER = bytes.fromhex("1f43b675")


def alpha_hashes(path):
    """libvpx exposes the additional plane that a color-only decode may ignore."""
    output = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-xerror", "-c:v", "libvpx",
        "-i", str(path), "-vf", "alphaextract", "-fps_mode", "passthrough",
        "-f", "framehash", "-hash", "sha256", "-",
    ], text=True)
    return [line.split(",")[-1].strip() for line in output.splitlines()
            if line and not line.startswith("#")]


def reference(folder, source):
    """Locate Cluster boundaries near independently demuxed keyframe positions."""
    chunks = sorted((folder / "chunks").glob("*.bin"))
    capture = json.loads((folder / "capture.json").read_text())
    assert len(chunks) == capture["expected_count"]
    sizes = [p.stat().st_size for p in chunks]
    assert all(sizes), "Use an intact control recording"
    offsets = list(itertools.accumulate(sizes, initial=0))
    data = b"".join(p.read_bytes() for p in chunks)
    source.write_bytes(data)
    probe = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0",
        "-show_entries", "packet=flags,pos:packet_side_data=side_data_type,block_additional_id", "-of", "json", str(source),
    ]))["packets"]
    keys = [i for i, p in enumerate(probe) if "K" in p["flags"]]
    assert keys and keys[0] == 0
    starts = []
    for key in keys:
        pos = int(probe[key]["pos"])
        start = data.rfind(MARKER, max(0, pos - 48), pos)
        assert start >= 0 and (not starts or start > starts[-1])
        starts.append(start)
    keys.append(len(probe))
    starts.append(len(data))
    original = packets(source)
    groups = [(starts[i], starts[i+1], original[keys[i]:keys[i+1]])
              for i in range(len(keys) - 1)]
    has_alpha = any(any(side.get("side_data_type") == "Matroska BlockAdditional"
                        for side in packet.get("side_data_list", [])) for packet in probe)
    planes = {}
    if has_alpha:
        decoded = alpha_hashes(source)
        assert len(decoded) == len(original) and len(set(decoded)) > 1
        planes = dict(zip(original, decoded))
    print(f"control: {len(probe)} packets, {len(planes)} dynamic alpha hashes")
    return chunks, offsets, data, groups, planes


def check_case(folder, work, control, missing):
    chunks, offsets, data, groups, planes = control
    work.mkdir()
    shutil.copyfile(folder / "capture.json", work / "capture.json")
    (work / "chunks").mkdir()
    for i, chunk in enumerate(chunks):
        if i != missing:
            shutil.copyfile(chunk, work / "chunks" / chunk.name)
    # A live Cluster needs a following sibling marker, or the original EOF.
    # Even a partial header loss must prevent recovery.
    expected = []
    for start, end, frames in groups:
        if missing is None or (offsets[missing] >= groups[0][0] and
                (end + len(MARKER) <= offsets[missing] or start >= offsets[missing + 1])):
            expected.append((start, end, frames))
    result = subprocess.run([
        "node", str(CLI), "--manifest", "capture.json", "--json",
        "--export", "--out-dir", "export",
    ], cwd=work, text=True, capture_output=True, check=False)
    assert result.returncode == (0 if expected else 3), (missing, result.stdout, result.stderr)
    report = json.loads(result.stdout)["report"]
    assert report["missing"] == ([] if missing is None else [missing])
    recovered = []
    spans = []
    counts = []
    for index, segment in enumerate(report["segments"], 1):
        path = work / "export" / f"recovered-{index}.webm"
        subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-xerror",
                        "-i", str(path), "-f", "null", "-"], check=True)
        actual = packets(path)
        assert len(actual) == segment["frames"]
        if planes:
            assert alpha_hashes(path) == [planes[p] for p in actual], "alpha plane changed"
        counts.append(len(actual))
        recovered.extend(actual)
        raw = bytearray()
        for cluster in segment["clusters"]:
            assert cluster["alpha"] == bool(planes)
            span = cluster["source"]
            start = offsets[span["first_chunk"]] + span["first_offset"]
            end = offsets[span["last_chunk"]] + span["end_offset"]
            assert end - start == span["bytes"]
            assert not spans or spans[-1][1] <= start
            spans.append((start, end))
            raw.extend(data[start:end])
        assert path.read_bytes().endswith(raw), "Cluster bytes changed"
    assert spans == [(a, b) for a, b, _ in expected], (missing, spans, expected)
    assert recovered == [p for _, _, frames in expected for p in frames], missing
    if not expected:
        assert not (work / "export").exists()
    print(f"{folder.name}  missing={str(missing):>4}  verified={counts}")
    return len(recovered)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, nargs="?", default=ROOT / "fixtures/chrome/opaque")
    parser.add_argument("--all-gaps", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        control = reference(args.folder, root / "source.webm")
        n = len(control[0])
        gaps = range(n) if args.all_gaps else [min(7, n - 1)]
        for gap in [None, *gaps]:
            check_case(args.folder, root / str(gap), control, gap)


if __name__ == "__main__":
    main()
