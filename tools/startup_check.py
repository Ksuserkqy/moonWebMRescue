"""Verify the late first Opus packet against independently demuxed Chrome media."""

from hashlib import sha256
from itertools import accumulate
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from av_check import decode, offset, probe
from browser_check import CLI, MARKER, ROOT

FOLDER = ROOT / "examples/late-audio"


def run(work, spec, parts, *, original=None, partial=False, blocked=False):
    """Supply only the numbered files and, when requested, a renamed backup."""
    (work / "chunks").mkdir(parents=True)
    for i, data in enumerate(parts):
        if data is not None:
            (work / "chunks" / f"{i:03d}.bin").write_bytes(data)
    manifest = dict(spec, expected_count=len(parts))
    args = ["node", CLI, "--manifest", "capture.json", "--trace-ms", "0",
            "--json", "--export", "--out-dir", "out"]
    if partial:
        args.append("--keep-prefix")
    if original is not None:
        manifest["sha256"] = [sha256(data).hexdigest() for data in original]
        (work / "cache.part").write_bytes(original[1])
        args.extend(["--backup", "cache.part"])
    (work / "capture.json").write_text(json.dumps(manifest), encoding="utf-8")
    result = subprocess.run(args, cwd=work, capture_output=True, text=True)
    assert result.returncode == (3 if blocked else 0), (work.name, result.stderr, result.stdout[:200])
    doc = json.loads(result.stdout)
    assert doc["exported"] == len(doc["report"]["segments"]) == (0 if blocked else 1)
    assert doc["report"]["missing"] == [i for i, data in enumerate(parts) if data is None]
    if blocked:
        assert not (work / "out").exists()
    return doc, work / "out/recovered-1.webm"


def verify(root):
    spec = json.loads((FOLDER / "capture.json").read_text(encoding="utf-8"))
    parts = [(FOLDER / "chunks" / f"{i:03d}.bin").read_bytes()
             for i in range(spec["expected_count"])]
    head, chunk, *rest = parts
    # The reference exists only for ffprobe and FFmpeg, outside each CLI input.
    source = root / "control.webm"
    source.write_bytes(b"".join(parts))
    rows = probe(source)
    packets = [p for p, _, _ in rows]
    audio = [(p, pos, end) for p, pos, end in rows if p.track == 1]
    pictures, pcm = decode(source)
    assert len(pictures) == len(audio) == 70 and len(pcm) == 70 * 2880
    assert len(rows) == 140 and packets[0].track == 0 and packets[0].key and packets[0].pts == 0
    assert [p.pts for p, _, _ in audio[:3]] == [658, 718, 775]
    # All offsets below are local to chunk 001, which follows a one-byte 000.
    first = rows[0][1] - len(head)
    marker = chunk.rindex(MARKER, 0, first)
    opus = audio[0][1] - len(head)
    second = audio[1][1] - len(head)
    # The third audio packet is in the next Cluster, just before its keyframe.
    # Only look between known packet extents for the intervening Cluster ID.
    next_group = rows.index(audio[2])
    restart = chunk.index(MARKER, rows[next_group - 1][2] - len(head), audio[2][1] - len(head))
    key = packets[next_group + 1]
    assert next_group == 14 and key.track == 0 and key.pts == 832 and key.key

    # Cut within the Cluster ID, inside the first VP8 payload and in the
    # SimpleBlock header and payload of the first Opus packet. There are no missing bytes.
    split = [head, chunk[:marker+2], chunk[marker+2:first+16],
             chunk[first+16:opus+2], chunk[opus+2:opus+6], chunk[opus+6:], *rest]
    # A wrong Opus TOC declares a duration other than 60 ms.
    bad = [head, chunk[:opus+4] + b"\x00" + chunk[opus+5:], *rest]
    for name, slots in [("original", parts), ("split", split), ("backup", bad)]:
        doc, out = run(root / name, spec, slots, original=parts if name == "backup" else None)
        report = doc["report"]
        assert not report["gaps"], (name, report["gaps"])
        segment = report["segments"][0]
        assert segment["start_ms"] == 0 and segment["frames"] == 70
        assert segment["audio"] == dict(packets=70, start_ms=658, last_ms=audio[-1][0].pts,
                                        warmup_until_ms=775)
        frame = doc["trace"]["frame"]
        assert frame["key"] and frame["pts_ms"] == 0
        offsets = list(accumulate(map(len, slots), initial=0))
        assert offset(frame["source"], offsets) == (rows[0][1] + 4, rows[0][2])
        onset = segment["onset"]
        assert onset["offset_ms"] == 658 and onset["leading_frames"] == 10
        assert offset(onset["first_packet"], offsets) == (audio[0][1] + 4, audio[0][2])
        if name == "backup":
            assert doc["backup"]["fills"] == [dict(chunk=1, candidate_index=0, replaced=True)]
            assert (root / name / "chunks/001.bin").read_bytes() == bad[1]
        assert [p for p, _, _ in probe(out)] == packets, name
        assert decode(out) == (pictures, pcm), name

    # A missing slot after the header removes the evidence for a late start.
    # Invalid packets and a jump of 81 ms must still invalidate the first group.
    hole = [head, chunk[:marker], None, chunk[marker:], *rest]
    cut = [head, chunk[:opus+6], None, chunk[audio[0][2]-len(head):], *rest]
    jump = [head, chunk[:second+1] + (658 + 81).to_bytes(2, "big") + chunk[second+3:], *rest]
    for name, slots, reason in [
        ("hole", hole, "av_skew"), ("cut", cut, "truncated_live_cluster"),
        ("invalid", bad, "invalid_opus"), ("jump", jump, "audio_discontinuity"),
    ]:
        doc, out = run(root / name, spec, slots, partial=True)
        gap, = doc["report"]["gaps"]
        assert doc["trace"]["frame"] is None and gap["resume_ms"] == 832
        assert gap["discarded"][0]["reason"] == reason, (name, gap)
        assert [p for p, _, _ in probe(out)] == packets[next_group:], name
        frames, samples = decode(out)
        assert frames == pictures[12:] and len(samples) == 68 * 2880
        assert samples[2 * 2880:] == pcm[4 * 2880:], name

    # Two packets alone cannot establish a warm decoder.
    short = [head, chunk[:restart + len(MARKER)]]
    doc, _ = run(root / "short", spec, short, partial=True, blocked=True)
    assert doc["report"]["gaps"][0]["discarded"][0]["reason"] == "insufficient_av_warmup"
    print("PASS  Late Opus at 658 ms: 70 VP8 + 70 Opus, all pixels and 201600 PCM samples;"
          " four strict restarts at 832 ms and one blocked warmup")


if __name__ == "__main__":
    if not __debug__:
        sys.exit("Assertions are required")
    with TemporaryDirectory() as tmp:
        verify(Path(tmp))
