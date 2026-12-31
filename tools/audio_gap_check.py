"""Remove whole Clusters without leaving a numbered hole in a Chrome capture."""

from itertools import accumulate
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from archive_check import check_zip
from av_check import control, decode, offset, probe
from browser_check import CLI, MARKER
from startup_check import FOLDER


def export(work, parts, archive=False):
    work.mkdir()
    if len(parts) == 1:
        (work / "recording.webm").write_bytes(parts[0])
        source = ["--input", "recording.webm"]
    else:
        (work / "chunks").mkdir()
        for i, data in enumerate(parts):
            assert data
            (work / "chunks" / f"{i:03d}.bin").write_bytes(data)
        spec = json.loads((FOLDER / "capture.json").read_text(encoding="utf-8"))
        spec["expected_count"] = len(parts)
        (work / "capture.json").write_text(json.dumps(spec), encoding="utf-8")
        source = ["--manifest", "capture.json"]
    cmd = ["node", CLI, *source, "--json", "--export", "--out-dir"]
    summary = subprocess.check_output([*cmd, "files"], cwd=work)
    if archive:
        assert subprocess.check_output([*cmd, "bundle", "--zip"], cwd=work) == summary
        check_zip((work / "bundle/webmrescue.zip").read_bytes(), summary, work / "files")
    if len(parts) == 1 and work.name == "single":
        human = subprocess.check_output(["node", CLI, *source], cwd=work).decode()
        assert "audio_discontinuity" in human and "121 ms" in human and "1667 ms" in human
        assert "跳过时间窗" not in human
    return json.loads(summary)


def verify(root):
    # ffprobe determines packet positions before we search between packets
    # for Cluster boundaries. Never pass this control file to the CLI.
    chunks = sorted((FOLDER / "chunks").glob("*.bin"))
    raw, groups, pictures, sound, pcm = control(root / "control.webm", chunks, fixed=False)
    assert len(pictures) == len(sound) == 70
    assert [(p.track, p.pts) for i in (5, 14) for p in groups[i][2]] == [(1, 1622), (1, 3300)]

    def trial(name, parts, expected, breaks, totals, *, short=False, archive=False):
        work = root / name
        doc = export(work, parts, archive)
        report = doc["report"]
        assert report["missing"] == []
        assert doc["exported"] == len(report["segments"]) == len(expected), (name, report["gaps"])
        if short:
            # A keyframe followed by only two audio packets is not a restart.
            gap, = report["gaps"]
            assert gap.get("resume_ms") is None and gap["discarded"]
        else:
            assert report["gaps"] == [
                dict(resume_ms=resume, missing=[], mismatched=[], discarded=[],
                     discontinuity=dict(reason="audio_discontinuity", before_ms=before, after_ms=after))
                for before, after, resume in breaks
            ], (name, report["gaps"])
        damaged = b"".join(parts)
        offsets = list(accumulate(map(len, parts), initial=0))
        frames = packets = 0
        for i, (segment, kept) in enumerate(zip(report["segments"], expected), 1):
            out = work / "files" / f"recovered-{i}.webm"
            wanted = [p for _, _, items in kept for p in items]
            video = [p for p in wanted if p.track == 0]
            audio = [p for p in wanted if p.track == 1]
            assert video[0].key and segment["frames"] == len(video)
            assert (segment["start_ms"], segment["last_ms"]) == (video[0].pts, video[-1].pts)
            assert segment["audio"] == dict(packets=len(audio), start_ms=audio[0].pts,
                                            last_ms=audio[-1].pts, warmup_until_ms=audio[2].pts)
            start, end = offset(segment["source"], offsets)
            assert damaged[start:end] == raw[kept[0][0]:kept[-1][1]]
            # Packet equality includes stream, PTS, key flag and encoded SHA-256.
            assert [p for p, _, _ in probe(out)] == wanted, (name, i)
            images, samples = decode(out)
            assert images == [pictures[p] for p in video]
            assert len(samples) == len(audio) * 2880
            begin = sound.index(audio[0]) * 2880
            warmup = 2 * 2880
            assert samples[warmup:] == pcm[begin + warmup:begin + len(samples)], (name, i)
            frames += len(video)
            packets += len(audio)
        assert (frames, packets) == totals, name

    # Re-split across the *next* Cluster ID, with and without the audio-only
    # Cluster. Adjacent files alone must never introduce an extra segment.
    start, end, _ = groups[5]
    assert raw[end:end+4] == MARKER and end - start == 350
    trial("intact", [raw[:end+2], raw[end+2:]], [groups], [], (70, 70))
    for name, parts in [("single", [raw[:start] + raw[end:]]),
                        ("split", [raw[:start] + raw[end:end+2], raw[end+2:]])]:
        trial(name, parts, [groups[:5], groups[6:]], [(1560, 1681, 1667)], (70, 69), archive=True)

    left, right, _ = groups[14]
    trial("twice", [raw[:start] + raw[end:left] + raw[right:]],
          [groups[:5], groups[6:14], groups[15:]],
          [(1560, 1681, 1667), (3237, 3359, 3333)], (70, 68))
    # This time the deleted Cluster also carries two pictures. Audio precedes
    # the next video keyframe. Neither missing picture may be recreated.
    left, right, _ = groups[18]
    trial("both", [raw[:left] + raw[right:]], [groups[:18], groups[19:]],
          [(3957, 4136, 4165)], (68, 68))
    trial("short", [raw[:left] + raw[right:groups[19][1]]], [groups[:18]], [], (58, 56), short=True)
    print("PASS  Opus discontinuities: 6 scenarios, 70 VP8 + 69 Opus after a single audio loss;"
          " packet hashes, timestamps, pictures, PCM after warmup and ZIP")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without disabling assertions")
    with TemporaryDirectory() as tmp:
        verify(Path(tmp))
