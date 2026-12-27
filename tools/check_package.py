"""Install the packaged module in a clean consumer and run the documented example."""

from argparse import ArgumentParser
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
MODULE = "Ksuserkqy/webmrescue"
TARGETS = ("js", "native", "wasm", "wasm-gc")


def moon(cwd, *args):
    return subprocess.run(["moon", *args], cwd=cwd, text=True, check=True,
                          stdout=subprocess.PIPE).stdout


def unpack(folder, version):
    moon(ROOT, "package")
    archive = ROOT / "_build/publish" / f"{MODULE.replace('/', '-')}-{version}.zip"
    allowed = {"moon.mod", "LICENSE", "README.md", "MOONCAKES.md"}
    for package in ("rescue", "opus"):
        allowed.update({f"{package}/moon.pkg", f"{package}/pkg.generated.mbti"})
        allowed.update(p.relative_to(ROOT).as_posix() for p in (ROOT / package).glob("*.mbt")
                       if not p.name.startswith("."))
    with ZipFile(archive) as z:
        names = set(z.namelist())
        if names != allowed or len(names) != len(z.namelist()):
            raise ValueError(f"Unexpected or missing package entries: {sorted(names ^ allowed)}")
        for name in sorted(allowed):
            src = ROOT / name
            data = z.read(name)
            if src.is_symlink() or data != src.read_bytes():
                raise ValueError(f"Unexpected contents in {name}")
            dest = folder / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(data)
    print(f"Verified {len(allowed)} source, interface, test, guide and license files")
    moon(folder, "check", "--target", "all", "--deny-warn")
    moon(folder, "doc")
    # A custom readme path can be present in the ZIP yet leave the module
    # homepage empty. Check the resource actually emitted by the doc tool.
    resource = folder / "_build/doc" / MODULE / "resource.json"
    page = json.loads(resource.read_text(encoding="utf-8"))
    readme = (folder / "README.md").read_text(encoding="utf-8")
    if (page.get("readme_content") != readme or
            page["meta_info"].get("readme") != "README.md" or
            f"moon add {MODULE}@{version}" not in readme.splitlines()):
        raise ValueError("Generated module homepage must include the versioned README")
    print("Module homepage matches README.md and its install command")
    print("Packed library tests:", moon(folder, "test", "--deny-warn").strip())


def check_consumer(work, version, registry):
    # Read examples as data. Never evaluate shell instructions from Markdown.
    guide = (ROOT / "MOONCAKES.md").read_text(encoding="utf-8")

    def block(language):
        value, = re.findall(r"^```" + language + r"\n(.*?)^```$", guide, re.M | re.S)
        return value

    dep = f"{MODULE}@{version}"
    if f"moon add {dep}" not in block("sh").splitlines():
        raise ValueError("The guide must install the version in moon.mod")
    app = work / "playback"
    moon(work, "new", "--user", "example", "--name", "playback", "playback")
    if registry:
        moon(app, "add", dep)
    else:
        unpack(work / "lib", version)
        with (app / "moon.mod").open("a", encoding="utf-8") as mod:
            mod.write(f'\nimport {{\n  "{dep}",\n}}\n')
        moon(work, "work", "init", "lib", "playback")
    (app / "cmd/main/moon.pkg").write_text(block("moonbit"), encoding="utf-8")
    (app / "cmd/main/main.mbt").write_text(block("mbt"), encoding="utf-8")
    # Reuse the repository's end-to-end public API test, without any host code,
    # reference files, complete recording, or pre-generated embedded inputs.
    example = app / "examples/trace"
    example.mkdir(parents=True)
    for name in ("moon.pkg", "main.mbt", "example_wbtest.mbt"):
        shutil.copyfile(ROOT / "examples/trace" / name, example / name)
    chunks = app / "fixtures/chunks"
    chunks.mkdir(parents=True)
    for i in (0, 1, 3, 4):
        shutil.copyfile(ROOT / "fixtures/chunks" / f"{i:03}.bin", chunks / f"{i:03}.bin")
    for target in TARGETS:
        output = moon(app, "run", "cmd/main", "--target", target)
        if output.strip() != block("text").strip():
            raise ValueError(f"{target} output differs from the guide: {output!r}")
        result = moon(app, "test", "examples/trace", "--target", target, "--deny-warn")
        if not re.search(r"Total tests: [1-9]\d*,", result):
            raise RuntimeError(f"No trace tests ran on {target}")
        print(f"{target}: guide matched, {result.strip()}")


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--registry", action="store_true",
                        help="use the public Mooncakes version instead of the local archive")
    args = parser.parse_args()
    manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
    version, = re.findall(r'^version\s*=\s*"(\d+\.\d+\.\d+)"\s*$', manifest, re.M)
    with tempfile.TemporaryDirectory() as tmp:
        check_consumer(Path(tmp), version, args.registry)


if __name__ == "__main__":
    main()
