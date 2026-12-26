"""Report this run's pure-library coverage without reading other builds' logs."""

from argparse import ArgumentParser
from pathlib import Path
import subprocess
import tempfile


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--uncovered", action="store_true", help="show missed lines")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["moon", "test", "rescue", "opus", "--target", "js",
                        "--enable-coverage", "--deny-warn", "--target-dir", tmp],
                       cwd=root, check=True)
        # moon coverage can otherwise discover unrelated nested builds or
        # stale runs. Bind both compiler metadata and runtime hits explicitly.
        build = Path(tmp)
        sources = sorted(build.rglob("*.trace.source"))
        logs = sorted(build.glob("moonbit_coverage_*.txt"))
        if not logs or {s.parent.name for s in sources} != {"rescue", "opus"}:
            raise RuntimeError("missing or unexpected coverage data for rescue and opus")
        hits = build / "hits.txt"
        hits.write_bytes(b"".join(log.read_bytes() for log in logs))
        kind = "simp_caret" if args.uncovered else "full_summary"
        subprocess.run(["moon", "coverage", "report", "-f", kind, "-t", hits, *sources],
                       cwd=root, check=True)


if __name__ == "__main__":
    main()
