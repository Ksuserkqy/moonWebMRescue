"""可选对照实验。先运行 moon run . -- --export。"""
from pathlib import Path
import json
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "fixtures"

def packets(path):
    data = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0",
        "-show_packets", "-show_data_hash", "sha256", "-of", "json", str(path)
    ])
    return [(p["pts_time"], p["data_hash"]) for p in json.loads(data)["packets"]]

def main():
    source = packets(FIXTURES / "complete.webm")
    recovered = []
    for n in (1, 2):
        path = ROOT / f"recovered-{n}.webm"
        if not path.is_file():
            raise SystemExit("请先在当前目录运行 moon run . -- --export")
        subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-xerror", "-i", str(path),
                        "-f", "null", "-"], check=True)
        recovered.extend(packets(path))
    expected = source[:10]+source[15:]
    if len(source)!=25 or recovered!=expected:
        raise SystemExit("恢复结果与样例的原始时间戳或帧内容不一致。")
    print("恢复的 20 帧均可解码，时间戳和编码数据与原片一致。",flush=True)
    with tempfile.TemporaryDirectory() as folder:
        joined = Path(folder) / "joined.webm"
        output = Path(folder) / "ordinary.webm"
        joined.write_bytes(b"".join(path.read_bytes() for path in sorted((FIXTURES / "chunks").glob("*.bin"))))
        run = subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-i", str(joined),
                              "-map", "0:v", "-c", "copy", str(output)], capture_output=True)
        if run.returncode:
            print("本机 FFmpeg 直接封装失败。", run.stderr.decode(errors="replace"))
            return
        comparison = packets(output)
        changed = [t for t, data in comparison if (t, data) not in source]
        print("直接拼接后交给 FFmpeg 封装得到", len(comparison), "帧。与原始帧不符的时间点（秒）",changed)
        if run.stderr:
            print("以下是 FFmpeg 对故意损坏的对照输入给出的诊断。")
            print(run.stderr.decode(errors="replace").strip())

if __name__=="__main__":
    main()
