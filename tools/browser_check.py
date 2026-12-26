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


def block_ends(data, start, end, probe):
    """Check the fixed Chrome layout against each ffprobe packet position.
    For an alpha packet the boundary must include the *entire* outer BlockGroup.
    This oracle is deliberately profile-specific and never used by the CLI.
    """
    def bounds(pos):
        first = data[pos + 1]
        width = 9 - first.bit_length()
        assert 1 <= width <= 8
        body = pos + 1 + width
        size = int.from_bytes(data[pos + 1:body], "big") & ((1 << (7 * width)) - 1)
        assert body + size <= end
        return body, body + size

    assert data[start + 4:start + 13] == bytes.fromhex("01ffffffffffffffe7")
    _, pos = bounds(start + 12)
    ends = []
    for packet in probe:
        assert data[pos] in (0xA0, 0xA3)
        payload, nxt = bounds(pos)
        if data[pos] == 0xA0:
            assert data[payload] == 0xA1
            payload, color_end = bounds(payload)
            assert color_end < nxt
        assert int(packet["pos"]) == payload
        ends.append(nxt)
        pos = nxt
    assert pos == end
    return ends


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
    ends = {start: block_ends(data, start, end, probe[keys[i]:keys[i+1]])
            for i, (start, end, _) in enumerate(groups)}
    has_alpha = any(any(side.get("side_data_type") == "Matroska BlockAdditional"
                        for side in packet.get("side_data_list", [])) for packet in probe)
    planes = {}
    if has_alpha:
        decoded = alpha_hashes(source)
        assert len(decoded) == len(original) and len(set(decoded)) > 1
        planes = dict(zip(original, decoded))
    print(f"control: {len(probe)} packets, {len(planes)} dynamic alpha hashes")
    return chunks, offsets, data, groups, planes, ends


def check_case(folder, work, control, missing, keep_prefix=False):
    chunks, offsets, data, groups, planes, ends = control
    work.mkdir()
    shutil.copyfile(folder / "capture.json", work / "capture.json")
    (work / "chunks").mkdir()
    for i, chunk in enumerate(chunks):
        if i != missing:
            shutil.copyfile(chunk, work / "chunks" / chunk.name)
    # A live Cluster needs a following sibling marker, or the original EOF.
    # Even a partial header loss must prevent recovery.
    expected = []
    prefix = None
    for start, end, frames in groups:
        if missing is None or (offsets[missing] >= groups[0][0] and
                (end + len(MARKER) <= offsets[missing] or start >= offsets[missing + 1])):
            expected.append((start, end, frames))
        elif keep_prefix and start < offsets[missing] < end + len(MARKER):
            # The gap may cut a frame, its size field, or even the next marker.
            present = [p for p in ends[start] if p <= offsets[missing]]
            if present:
                prefix = (start, present[-1])
                expected.append((*prefix, frames[:len(present)]))
    result = subprocess.run([
        "node", str(CLI), "--manifest", "capture.json", "--json",
        "--export", "--out-dir", "export", *(["--keep-prefix"] if keep_prefix else []),
    ], cwd=work, text=True, capture_output=True, check=False)
    assert result.returncode == (0 if expected else 3), (missing, result.stdout, result.stderr)
    report = json.loads(result.stdout)["report"]
    assert report["keep_prefix"] is keep_prefix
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
            assert (cluster["boundary"] == "prefix") == ((start, end) == prefix)
            spans.append((start, end))
            raw.extend(data[start:end])
        assert path.read_bytes().endswith(raw), "Cluster bytes changed"
    assert spans == [(a, b) for a, b, _ in expected], (missing, spans, expected)
    assert recovered == [p for _, _, frames in expected for p in frames], missing
    if not expected:
        assert not (work / "export").exists()
    print(f"{folder.name}  missing={str(missing):>4}  verified={counts}")
    return recovered


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, nargs="?", default=ROOT / "fixtures/chrome/opaque")
    parser.add_argument("--all-gaps", action="store_true")
    parser.add_argument("--keep-prefix", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        control = reference(args.folder, root / "source.webm")
        n = len(control[0])
        gaps = range(n) if args.all_gaps else [min(7, n - 1)]
        for gap in [None, *gaps]:
            check_case(args.folder, root / str(gap), control, gap, args.keep_prefix)


if __name__ == "__main__":
    main()
