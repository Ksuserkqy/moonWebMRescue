"""Cross-check a VP8 recording with several Clusters per keyframe interval."""

import json
from pathlib import Path
import subprocess
import tempfile

from browser_check import CLI, MARKER
from compare import packets


def pixels(path):
    output = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-xerror", "-c:v", "libvpx",
        "-i", path, "-fps_mode", "passthrough", "-f", "framehash", "-hash", "sha256", "-",
    ], text=True)
    return [line.split(",")[-1].strip() for line in output.splitlines()
            if line and not line.startswith("#")]


def verify(tmp):
    source = tmp / "control.webm"
    subprocess.run([
        "ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i",
        "testsrc2=size=160x96:rate=10:duration=6", "-c:v", "libvpx", "-b:v", "260k",
        "-g", "20", "-keyint_min", "20", "-auto-alt-ref", "0", "-lag-in-frames", "0",
        "-threads", "1", "-cluster_time_limit", "450", "-cluster_size_limit", "1000000",
        "-an", source,
    ], check=True)
    raw = source.read_bytes()
    probe = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-show_entries", "packet=pos,size,flags", "-of", "json", source,
    ]))["packets"]
    encoded, images = packets(source), pixels(source)
    assert len(encoded) == len(images) == len(probe) == 60
    keys = [i for i, p in enumerate(probe) if "K" in p["flags"]]
    assert keys == [0, 20, 40]

    # ffprobe reports the track byte. Search only between SimpleBlock
    # payloads, never inside compressed data. The final Cues are not media.
    starts, first = [], []
    end = 0
    for i, packet in enumerate(probe):
        pos = int(packet["pos"])
        marker = raw.rfind(MARKER, end, pos)
        if marker >= 0:
            starts.append(marker)
            first.append(i)
        assert raw[pos] == 0x81
        end = pos + 4 + int(packet["size"])
    assert first == list(range(0, 60, 5)), first
    starts.append(end)
    first.append(len(probe))
    manifest = tmp / "capture.json"
    manifest.write_text(json.dumps({
        "mime": "video/webm", "directory": "chunks", "pattern": "NN.bin",
        "sequence_base": 0, "expected_count": len(starts),
    }), encoding="utf-8")
    parts = tmp / "chunks"
    parts.mkdir()
    (parts / "00.bin").write_bytes(raw[:starts[0]])
    for i, (a, b) in enumerate(zip(starts, starts[1:]), 1):
        (parts / f"{i:02}.bin").write_bytes(raw[a:b])

    total = 0
    for missing in range(len(starts)):
        # Slot 0 holds initialization. The first trial keeps every slot.
        if missing:
            slot = parts / f"{missing:02}.bin"
            slot.unlink()
        out = tmp / f"out-{missing}"
        result = json.loads(subprocess.check_output([
            "node", CLI, "--manifest", manifest, "--json", "--trace-ms", "650",
            "--export", "--out-dir", out,
        ]))
        if missing:
            slot.write_bytes(raw[starts[missing - 1]:starts[missing]])
        report = result["report"]
        assert report["missing"] == ([missing] if missing else [])
        lost = first[missing - 1] if missing else 60
        resume = next((k for k in keys if k > lost), 60)
        expected = [(a, b) for a, b in [(0, lost), (resume, 60)] if a < b]
        assert len(report["segments"]) == result["exported"] == len(expected)
        trace = result["trace"]["frame"]
        if lost > 6:
            assert trace["pts_ms"] == 600 and not trace["key"]
            assert trace["source"]["first_chunk"] == 2
        else:
            assert trace is None
        for i, ((a, b), segment) in enumerate(zip(expected, report["segments"], strict=True), 1):
            path = out / f"recovered-{i}.webm"
            left, right = first.index(a), first.index(b)
            assert segment["frames"] == b - a
            assert segment["source"]["first_chunk"] == left + 1
            assert segment["source"]["last_chunk"] == right
            assert [c["starts_with_keyframe"] for c in segment["clusters"]] == [
                n in keys for n in first[left:right]]
            assert path.read_bytes().endswith(raw[starts[left]:starts[right]])
            assert packets(path) == encoded[a:b]
            assert pixels(path) == images[a:b]
            total += b - a
    print(f"VP8 continuation: {len(starts)} scenarios, {total} packet and decoded image pairs")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without disabling assertions")
    with tempfile.TemporaryDirectory() as work:
        verify(Path(work))
