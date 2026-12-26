"""Check store-only ZIP interoperability without using the MoonBit writer."""

from io import BytesIO
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
from zipfile import ZipFile, ZIP_STORED

from browser_check import CLI, ROOT


def check_zip(raw, summary, files):
    expected = json.loads(summary)["exported"]
    assert expected > 0
    names = [f"recovered-{i + 1}.webm" for i in range(expected)]
    with ZipFile(BytesIO(raw)) as archive:
        assert archive.namelist() == names + ["webmrescue.json"]
        assert not archive.comment and archive.testzip() is None
        size = 22
        for member in archive.infolist():
            assert not member.extra and not member.comment
            assert member.date_time == (1980, 1, 1, 0, 0, 0)
            assert member.compress_type == ZIP_STORED
            assert member.external_attr >> 16 == 0o100600
            size += 30 + 46 + 2 * len(member.filename) + member.file_size
        assert size == len(raw)
        for name in names:
            assert archive.read(name) == (files / name).read_bytes()
        assert archive.read("webmrescue.json") == summary
    return expected


def trial(work, fixture, missing, prefix):
    chunks = work / "chunks"
    chunks.mkdir(parents=True)
    for slot in (fixture / "chunks").glob("*.bin"):
        if int(slot.stem) not in missing:
            shutil.copyfile(slot, chunks / slot.name)
    manifest = work / "local-name-not-for-export.json"
    shutil.copyfile(fixture / "capture.json", manifest)
    cli = ["node", CLI, "--manifest", manifest, "--export", "--json", "--trace-ms", "3150"]
    if prefix:
        cli.append("--keep-prefix")
    files = work / "files"
    expected = subprocess.check_output(cli + ["--out-dir", files])
    assert str(work).encode() not in expected and manifest.name.encode() not in expected
    assert json.loads(expected)["report"]["missing"] == missing
    destination = work / "archive"
    summary = subprocess.check_output(cli + ["--zip", "--out-dir", destination])
    assert summary == expected
    path = destination / "webmrescue.zip"
    assert list(destination.iterdir()) == [path]
    raw = path.read_bytes()
    count = check_zip(raw, summary, files)
    # A different destination cannot affect the output or its metadata.
    second = work / "again"
    subprocess.run(cli + ["--zip", "--out-dir", second], check=True, stdout=subprocess.DEVNULL)
    assert (second / path.name).read_bytes() == raw
    return count


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without disabling assertions")
    with tempfile.TemporaryDirectory() as tmp:
        cases = [(".", [2], False), ("chrome/voyage", [3, 9], False),
                 ("chrome/voyage", [3, 9], True), ("chrome/av", [7], False),
                 ("chrome/alpha", [7], False)]
        total = sum(trial(Path(tmp) / str(i), ROOT / "fixtures" / name, missing, prefix)
                    for i, (name, missing, prefix) in enumerate(cases))
        print(f"ZIP: {len(cases)} reports, {total} WebM files match individual exports")
