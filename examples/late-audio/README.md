# 首个音频包晚于画面 658 毫秒

这 19 个文件来自本项目的 [Canvas 与 Web Audio 合成脚本](../../tools/record.cjs)。Chrome 159.0.8154.113 在断网环境录制移动矩形、帧号与每秒一次的 10 毫秒同步脉冲。没有使用摄像头、麦克风或屏幕。素材随项目使用 [MIT 许可证](../../LICENSE)。

在仓库根目录运行以下命令。

```sh
moon run . -- --manifest examples/late-audio/capture.json --trace-ms 0
moon build --target js --release
python3 tools/startup_check.py
```

首片只有 1 字节。应得到 1 段 70 帧、70 包音频。视频第一帧在 0 毫秒，首个音频包在 658 毫秒。检查命令需要 FFmpeg 和 ffprobe。详见[时间戳与验证规则](../../docs/audio.md#首包晚到)。

如需新录制，请在配有 Chrome 和 playwright-core 的环境运行 `node tools/record.cjs _build/another-av --av`。脚本要求目标目录尚不存在。实际调度会改变首次录音时间和切片位置，请使用此处的固定分片复查上述数字。
