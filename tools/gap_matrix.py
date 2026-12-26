"""Check arbitrary hole patterns against an independently demuxed recording."""

import argparse
from decimal import Decimal
import json
from pathlib import Path
import subprocess
import tempfile

from browser_check import ROOT, reference


def main():
    if not __debug__:
        raise SystemExit("Run the matrix with Python assertions enabled.")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--full", action="store_true", help="check all 65,536 slot masks")
    args = parser.parse_args()
    folder = ROOT / "fixtures/chrome/voyage"
    with tempfile.TemporaryDirectory() as work:
        chunks, offsets, _, groups, planes, ends = reference(folder, Path(work) / "control.webm")
        assert len(chunks) == 16 and not planes
        # Only the test oracle sees these positions and hashes. The MoonBit
        # entry point gets just the surviving slots, exactly as in the browser.
        expected = []
        for start, end, frames in groups:
            packets = []
            for boundary, (pts, digest) in zip(ends[start], frames, strict=True):
                ms = Decimal(pts) * 1000
                assert ms == int(ms)
                packets.append([boundary, int(ms), digest.removeprefix("SHA256:")])
            expected.append({"start": start, "end": end, "packets": packets})
    subprocess.run(["node", "tools/gap_matrix.mjs"], cwd=ROOT, check=True, text=True,
                   input=json.dumps({"full": args.full, "offsets": offsets, "groups": expected}))


if __name__ == "__main__":
    main()
