"""Compare packet framing and 48 kHz duration with the system libopus."""

from base64 import b64encode
import ctypes as c
from ctypes.util import find_library
import json
from pathlib import Path
import random
import subprocess

PROBE = Path(__file__).resolve().parents[1] / "_build/js/release/build/tools/opus_probe/opus_probe.js"


def load_opus():
    path = find_library("opus")
    if not path:
        # Homebrew may be installed outside the macOS dynamic loader's search paths.
        for prefix in ["/opt/homebrew", "/usr/local"]:
            candidate = Path(prefix) / "opt/opus/lib/libopus.0.dylib"
            if candidate.is_file():
                path = str(candidate)
                break
    if not path:
        raise RuntimeError("Install the libopus shared library (libopus0 on Ubuntu)")
    lib = c.CDLL(path)
    lib.opus_get_version_string.restype = c.c_char_p
    lib.opus_packet_parse.argtypes = [c.c_char_p, c.c_int32, c.c_void_p, c.c_void_p,
                                      c.POINTER(c.c_int16), c.POINTER(c.c_int)]
    lib.opus_packet_get_nb_samples.argtypes = [c.c_char_p, c.c_int32, c.c_int32]
    lib.opus_packet_get_nb_channels.argtypes = [c.c_char_p]
    return lib


def reference(lib, data):
    sizes = (c.c_int16 * 48)()
    offset = c.c_int()
    frames = lib.opus_packet_parse(data, len(data), None, None, sizes, c.byref(offset))
    if frames < 0:
        return None
    return {
        "frames": frames,
        "samples_48k": lib.opus_packet_get_nb_samples(data, len(data), 48000),
        "stereo": lib.opus_packet_get_nb_channels(data) == 2,
        "empty_frames": list(sizes[:frames]).count(0),
        "padding": len(data) - offset.value - sum(sizes[:frames]),
    }


def corpus():
    rng = random.Random(0x4F505553)
    yield b""
    for toc in range(256):
        for length in [0, 1, 2, 3, 6, 20, 99, 255]:
            yield bytes([toc]) + rng.randbytes(length)
    for count in range(256):
        for toc in [3, 27, 131, 251]:
            yield bytes([toc, count]) + rng.randbytes(30)
    for toc in [0, 1, 2, 251]:
        for n in [1274, 1275, 1276, 2550, 2551]:
            yield bytes([toc]) + bytes(n)
    for n in [253, 254, 255, 256, 257]:
        yield bytes([251, 65, 255, 0]) + bytes(n)


def compare(inputs):
    lib = load_opus()
    values = [b64encode(data).decode("ascii") for data in inputs]
    actual = json.loads(subprocess.check_output(["node", PROBE], input=json.dumps(values), text=True))
    if len(actual) != len(inputs):
        raise AssertionError("Wrong number of packet results")
    accepted = 0
    for i, (data, result) in enumerate(zip(inputs, actual)):
        expected = reference(lib, data)
        if result:
            # libopus has no separate public VBR flag accessor.
            result.pop("vbr")
            accepted += 1
        if result != expected:
            raise AssertionError((i, data[:20].hex(), expected, result))
    print(lib.opus_get_version_string().decode(), len(inputs), "packet layouts agree,", accepted, "valid")


if __name__ == "__main__":
    compare(list(corpus()))
