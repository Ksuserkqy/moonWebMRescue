"""Check the fixed VP8 + Opus fixture or a fresh sync capture from record.cjs --av."""

import argparse

from array import array
from dataclasses import dataclass
import hashlib
import itertools
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from browser_check import CLI, MARKER, ROOT
from opus_check import compare as compare_opus

FOLDER = ROOT / "fixtures/chrome/av"


@dataclass(frozen=True)
class Packet:
    track: int
    pts: int
    key: bool
    digest: str


def probe(path):
    payload = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-show_packets", "-show_streams",
        "-show_data_hash", "sha256", "-show_entries",
        "stream=codec_name,time_base:packet=stream_index,pts,pos,size,flags,duration,data_hash",
        "-of", "json", path,
    ]))
    assert [(s["codec_name"], s["time_base"]) for s in payload["streams"]] == [
        ("vp8", "1/1000"), ("opus", "1/1000")]
    raw = path.read_bytes()
    rows = []
    for item in payload["packets"]:
        a = int(item["pos"])
        b = a + 4 + int(item["size"])
        # Chrome uses one frame per SimpleBlock, with a one-byte track number.
        frame = raw[a + 4:b]
        assert item["data_hash"] == "SHA256:" + hashlib.sha256(frame).hexdigest()
        if item["stream_index"] == 1:
            assert int(item["duration"]) == 60
        packet = Packet(item["stream_index"], int(item["pts"]), "K" in item["flags"], item["data_hash"])
        rows.append((packet, a, b))
    return rows


def decode(path):
    cmd = ["ffmpeg", "-nostdin", "-v", "error", "-xerror", "-copyts", "-i", path]
    hashes = subprocess.check_output(cmd + [
        "-map", "0:v:0", "-fps_mode", "passthrough", "-f", "framehash", "-hash", "sha256", "-",
    ], text=True)
    video = [line.split(",")[-1].strip() for line in hashes.splitlines() if line and line[0] != "#"]
    audio = array("h", subprocess.check_output(cmd + [
        "-map", "0:a:0", "-c:a", "pcm_s16le", "-f", "s16le", "-",
    ]))
    if sys.byteorder == "big":
        audio.byteswap()
    return video, audio


def control(source, chunks, *, fixed):
    original = b"".join(p.read_bytes() for p in chunks)
    source.write_bytes(original)
    packets = probe(source)
    # Search only *between* independently located packets. Compressed frame
    # bytes cannot create a false Cluster boundary in this oracle.
    groups = []
    last = 0
    for packet, start, end in packets:
        marker = original.rfind(MARKER, last, start)
        if marker >= 0:
            assert not groups or marker == last
            groups.append((marker, []))
        groups[-1][1].append(packet)
        last = end
    assert last == len(original)
    stops = [start for start, _ in groups[1:]] + [last]
    clusters = [(start, end, items) for (start, items), end in zip(groups, stops)]
    images, samples = decode(source)
    video = [p for p, _, _ in packets if p.track == 0]
    audio = [p for p, _, _ in packets if p.track == 1]
    assert len(video) == len(images) > 0 and len(audio) >= 3
    if fixed:
        assert len(video) == 70 and len(audio) == 80
    assert len(samples) == len(audio) * 2880
    assert max(samples) > 10000 and min(samples) < -10000, "missing sync pulses"
    compare_opus([original[a+4:b] for p, a, b in packets if p.track == 1])
    return original, clusters, dict(zip(video, images)), audio, samples


def expected(clusters, offsets, missing):
    if missing is None:
        return [clusters]
    if offsets[missing] < clusters[0][0]:
        return []
    # Unknown-sized Clusters need the next full sibling ID before a gap.
    left = [c for c in clusters if c[1] + len(MARKER) <= offsets[missing]]
    right = [c for c in clusters if c[0] >= offsets[missing+1]]
    while right:
        first_video = next((p for p in right[0][2] if p.track == 0), None)
        if first_video and first_video.key:
            break
        right.pop(0)
    result = []
    for side in [left, right]:
        video = [p for _, _, items in side for p in items if p.track == 0]
        audio = [p for _, _, items in side for p in items if p.track == 1]
        if video and len(audio) >= 3 and video[-1].pts >= audio[2].pts:
            result.append(side)
    return result


def offset(span, offsets):
    a = offsets[span["first_chunk"]] + span["first_offset"]
    b = offsets[span["last_chunk"]] + span["end_offset"]
    assert b - a == span["bytes"]
    return a, b


def main():
    if not __debug__:
        sys.exit("Assertions are required")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, nargs="?", default=FOLDER,
                        help="intact synthetic sync capture, not a private or damaged recording")
    folder = parser.parse_args().folder.resolve()
    fixed = folder == FOLDER.resolve()
    manifest = folder / "capture.json"
    spec = json.loads(manifest.read_text(encoding="utf-8"))
    count = spec["expected_count"]
    assert type(count) is int and 1 < count <= 256
    assert spec == dict(mime="video/webm;codecs=vp8,opus", sequence_base=0, expected_count=count,
                        directory="chunks", pattern="NNN.bin"), "expected record.cjs --av layout"
    if fixed:
        assert count == 20
    chunks = [folder / "chunks" / f"{i:03}.bin" for i in range(count)]
    assert all(p.is_file() and not p.is_symlink() and p.stat().st_size for p in chunks)
    offsets = list(itertools.accumulate((p.stat().st_size for p in chunks), initial=0))
    totals = [0, 0, 0]
    resumed_pulses = 0
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        raw, groups, pictures, sound, original = control(root / "control.webm", chunks, fixed=fixed)
        for gap in [None, *range(len(chunks))]:
            work = root / str(gap)
            (work / "chunks").mkdir(parents=True)
            shutil.copyfile(manifest, work / "capture.json")
            for i, chunk in enumerate(chunks):
                if i != gap:
                    shutil.copyfile(chunk, work / "chunks" / chunk.name)
            goal = expected(groups, offsets, gap)
            args = ["node", CLI, "--manifest", "capture.json", "--json", "--export", "--out-dir", "out"]
            result = subprocess.run(args, cwd=work, text=True, capture_output=True)
            assert result.returncode == (0 if goal else 3), (gap, result.stderr, result.stdout[:200])
            data = json.loads(result.stdout)
            report = data["report"]
            assert data["exported"] == len(report["segments"]) == len(goal)
            assert report["missing"] == ([] if gap is None else [gap])
            if not goal:
                assert not (work / "out").exists()
            for index, (segment, wanted) in enumerate(zip(report["segments"], goal), 1):
                out = work / "out" / f"recovered-{index}.webm"
                packets = [p for _, _, items in wanted for p in items]
                assert [p for p, _, _ in probe(out)] == packets, (gap, index)
                start, end = wanted[0][0], wanted[-1][1]
                assert offset(segment["source"], offsets) == (start, end)
                assert out.read_bytes().endswith(raw[start:end])
                assert [offset(c["source"], offsets) for c in segment["clusters"]] == [
                    (a, b) for a, b, _ in wanted]
                for cluster, (_, _, items) in zip(segment["clusters"], wanted):
                    frames = [p for p in items if p.track == 0]
                    assert cluster["frames"] == len(frames)
                    assert cluster["audio_packets"] == len(items) - len(frames)
                    assert cluster["starts_with_keyframe"] == bool(frames and frames[0].key)
                    assert (cluster["start_ms"], cluster["last_ms"]) == (items[0].pts, items[-1].pts)
                video = [p for p in packets if p.track == 0]
                audio = [p for p in packets if p.track == 1]
                assert video[0].key and len(video) == segment["frames"]
                assert segment["start_ms"] == video[0].pts and segment["last_ms"] == video[-1].pts
                assert segment["audio"] == dict(packets=len(audio), start_ms=audio[0].pts,
                    last_ms=audio[-1].pts, warmup_until_ms=audio[2].pts)
                onset = segment["onset"]
                assert onset["offset_ms"] == audio[0].pts - video[0].pts
                assert onset["leading_frames"] == sum(p.pts < audio[0].pts for p in video)
                a, b = offset(onset["first_packet"], offsets)
                assert start <= a < b <= end
                assert "SHA256:" + hashlib.sha256(raw[a:b]).hexdigest() == audio[0].digest
                assert audio[2].pts - audio[0].pts >= 80
                # Decode every segment in a fresh process. The first two Opus
                # packets carry decoder warm-up, not independently verified PCM.
                images, samples = decode(out)
                assert images == [pictures[p] for p in video]
                assert len(samples) == 2880 * len(audio)
                begin = sound.index(audio[0]) * 2880
                reference = original[begin:begin + len(samples)]
                assert samples[5760:] == reference[5760:], (gap, index, "PCM changed after warmup")
                if begin and max(reference[5760:]) > 10000:
                    resumed_pulses += 1
                totals[0] += 1
                totals[1] += len(video)
                totals[2] += len(audio)
    assert resumed_pulses > 0, "no sync pulses independently decoded after a cut"
    if fixed:
        assert totals == [35, 1203, 1357], totals
    print(f"VP8 + Opus: {count + 1} scenarios,", totals[0], "segments,", totals[1], "video and", totals[2], "audio packets")


if __name__ == "__main__":
    main()
