"""Package the tested Node CLI and offline HTML. Never publish or modify tags."""

from argparse import ArgumentParser
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from archive_check import check_zip
from browser_check import CLI, ROOT
from compare import packets


def cli_archive(folder):
    core = Path(os.getenv("MOON_HOME") or Path.home() / ".moon") / "lib/core"
    # Only ship the four surviving slots. Exclude reference media and local files.
    files = {
        "webmrescue.js": CLI,
        "README.md": ROOT / "docs/cli.md",
        "LICENSE": ROOT / "LICENSE",
        "moonbit-core/LICENSE": core / "LICENSE",
        "moonbit-core/NOTICE": core / "NOTICE",
        "fixtures/capture.json": ROOT / "fixtures/capture.json",
    }
    for slot in (0, 1, 3, 4):
        name = f"fixtures/chunks/{slot:03}.bin"
        files[name] = ROOT / name
    raw = BytesIO()
    with ZipFile(raw, "w") as archive:
        for name, source in files.items():
            info = ZipInfo(f"{folder}/{name}")  # Fixed timestamp and permissions.
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, source.read_bytes(), ZIP_DEFLATED, compresslevel=9)
    return raw.getvalue()


def test_cli(raw, folder, tmp):
    with ZipFile(BytesIO(raw)) as archive:
        assert archive.testzip() is None
        archive.extractall(tmp)
    cwd = tmp / folder

    def run(*args):
        return subprocess.check_output(["node", "webmrescue.js", *args], cwd=cwd)

    profile = json.loads(run("--loss-profile", "--json"))["loss_profile"]
    assert profile["missing"] == [2]
    assert [(t["chunk"], t["whole"]["frames"]) for t in profile["trials"]] == [
        (0, 0), (1, 15), (3, 15), (4, 10)]
    args = ["--trace-ms", "3150", "--json"]
    sample = json.loads(run(*args))
    assert sample["report"]["missing"] == [2]
    assert [s["frames"] for s in sample["report"]["segments"]] == [10, 10]
    assert sample["trace"]["frame"]["pts_ms"] == 3000
    assert json.loads(run("--trace-ms", "2200", "--json"))["trace"]["frame"] is None
    message = run("--trace-ms", "2200").decode("utf-8")
    assert "2200 ms 位于跳过的时间窗 [2000 ms, 3000 ms)" in message
    assert "[1:6375, 1:6725)" in message and "[3:0, 3:900)" in message
    numbered = ["--chunks", "fixtures/chunks", "--range", "0:4"]
    assert json.loads(run(*numbered, *args)) == sample
    files = tmp / "files"
    summary = run(*args, "--export", "--out-dir", files)
    bundle = tmp / "bundle"
    assert run(*numbered, *args, "--export", "--zip", "--out-dir", bundle) == summary
    assert check_zip((bundle / "webmrescue.zip").read_bytes(), summary, files) == 2
    control = packets(ROOT / "fixtures/complete.webm")
    assert len(control) == 25
    for i, expected in enumerate((control[:10], control[15:]), 1):
        video = files / f"recovered-{i}.webm"
        assert packets(video) == expected
        subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-xerror",
                        "-i", video, "-f", "null", "-"], check=True)


def package(out):
    mod = (ROOT / "moon.mod").read_text(encoding="utf-8")
    version, = re.findall(r'^version\s*=\s*"(\d+\.\d+\.\d+)"\s*$', mod, re.M)
    prefix = f"WebMRescue-v{version}"
    name = f"{prefix}-cli"
    cli = cli_archive(name)
    html = (ROOT / "_build/webmrescue.html").read_bytes()
    assert all(f'"{key}":['.encode() in html for key in ("voyage", "av", "alpha"))
    with tempfile.TemporaryDirectory() as tmp:
        test_cli(cli, name, Path(tmp))
    files = {f"{name}.zip": cli, f"{prefix}-offline.html": html}
    sums = "".join(f"{sha256(data).hexdigest()}  {file}\n" for file, data in files.items())
    out.mkdir(parents=True, exist_ok=False)
    for file, data in files.items():
        (out / file).write_bytes(data)
    (out / "SHA256SUMS.txt").write_bytes(sums.encode("ascii"))
    print(sums, end="")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run with assertions enabled")
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new directory for the three release assets")
    package(parser.parse_args().output)
