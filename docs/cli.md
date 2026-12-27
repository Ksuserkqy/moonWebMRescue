# WebMRescue 命令行版

从 [GitHub Releases](https://github.com/Ksuserkqy/moonWebMRescue/releases/latest) 下载文件名以 `-cli.zip` 结尾的压缩包。解压后进入含有 `webmrescue.js` 的文件夹。以下示例需要 Node.js 24，无需安装 MoonBit、npm 依赖或 FFmpeg。

## 先试五秒样例

```sh
node webmrescue.js
node webmrescue.js --trace-ms 2200
node webmrescue.js --trace-ms 3150 --json
node webmrescue.js --chunks fixtures/chunks --range 0:4 --export --zip --out-dir result
```

第一次运行读取随包的 `fixtures/capture.json`。002 缺失，003 和 004 的交界处切开了一个视频簇标记。预期跳过 2000 到 3000 毫秒，保留两段各 10 帧的画面。查 3150 毫秒应命中 3000 毫秒的关键帧，载荷来自 004 的字节区间 [15, 4193)。

查 2200 毫秒会显示已确认的跳过时间窗。报告中的 `[1:6375, 1:6725)` 表示 001 的最后 350 字节属于被截断的视频簇，`[3:0, 3:900)` 表示 003 开头还有 900 个无法识别为完整元素的字节。冒号左边是分片号，右边是片内的字节偏移，右端不计入范围。002 没有收到，工具不会为它假设字节数。

最后一条命令直接读取编号目录，生成 `result/webmrescue.zip`。解压后可分别播放两段视频，并用 `webmrescue.json` 核对来源。换一个空的输出目录再试，已有文件不会被覆盖。

## 分析自己的录屏

```sh
node webmrescue.js --input recording.webm --json
node webmrescue.js --manifest session/capture.json --keep-prefix --json
node webmrescue.js --chunks session/chunks --range 41:45 --json
node webmrescue.js --help
```

按实际路径和录制记录修改命令。没有清单时，目录中需要至少两个按同一规则编号的 `.bin` 或 `.part` 文件。填写原始首尾编号，包括可能丢失的端点。缺少可信录制头时停止导出。

仅显式指定 `--export` 才会写出视频。ZIP 未加密，含真实媒体内容。当前支持毫秒时间基的 VP8 WebM、特定透明度及 Chrome VP8 + Opus 布局，输入合计最多 256 MiB。结构通过不能证明画面与原片一致。

帮助与源码文档中的 `moon run . --` 对应本包的 `node webmrescue.js`。项目采用 MIT 许可，包内附项目的 `LICENSE` 和 MoonBit 核心库的 `moonbit-core/LICENSE`、`moonbit-core/NOTICE`。
