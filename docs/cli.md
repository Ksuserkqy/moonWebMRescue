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

## 缺口前后有什么画面

在解压目录执行 `node webmrescue.js --around-ms 2200`。前一帧在 1800 ms，后一帧在 3000 ms。改查 3000 时还能看到精确命中的关键帧。加 `--json` 可读出各帧的原始分片和载荷范围。查询只读，不与导出、逐片模拟或 `--trace-ms` 同用。

## 对照每个分片的影响

运行 `node webmrescue.js --loss-profile`。示例本来就缺 002，若再丢 001 或 003，可保留 15 帧。若再丢 004，只能保留 10 帧。每次只额外移除一片，原文件不变。可加 `--json` 或指定自己的清单。至少两个现存分片，最多 64 个槽位，总字节数 × 现存片数 × 2 不超过 512 MiB。

## 从改名的备份找回分片

需要在传输前从完整可信的分片生成过 SHA-256 清单。可以用 `node webmrescue.js --manifest session/capture.json --print-checksummed-manifest` 打印，另存为同目录下的 `checked.json`，并单独保管可信副本。随包的五秒样例本身缺片，无法补做这份清单。

假设现在只剩部分分片，另有两个文件可能是丢失分片的备份。将下面的路径换成实际位置。

```sh
node webmrescue.js --manifest session/checked.json --backup cache/a.part --backup cache/b.bin --json
```

如果只剩单独保管的清单，清单所指的分片子目录已不存在，可以直接用备份恢复。每个 `--backup` 指定一个文件，路径相对于工作目录。程序按内容摘要匹配，与文件名和原编号无关。保留验证通过的原分片，缺失或摘要不符时选用第一个匹配的备份。补片只在内存里进行。核对结果后可追加 `--export --zip --out-dir result`。

JSON 的 `backup.fills` 列出补回的原编号 `chunk`、从 0 开始的备份参数序号 `candidate_index` 及原件是否存在但摘要不符 `replaced`。`unresolved` 是仍未找回的编号，`report` 描述补片后的实际恢复结果。报告不含文件名或摘要。清单槽位和备份文件合计最多 65,536 个，原分片与全部备份合计最多 256 MiB，补片后的分片总量也须符合 256 MiB 上限。

## 核对音轨从哪里开始

对于支持的 VP8 + Opus 录制，执行 `node webmrescue.js --manifest capture.json --json`。在每个 `report.segments[]` 中，`onset.offset_ms` 是首个 Opus 包相对视频首帧的毫秒差，正值表示音频晚到。`onset.leading_frames` 统计音频包之前的画面数。`onset.first_packet` 给出首包载荷的分片编号与字节区间，左闭右开。`audio.warmup_until_ms` 指向第三包。命令行只检查结构。

## 复核网页上的受损样例

[打开少一包音频的录制](https://ksuserkqy.github.io/moonWebMRescue/#audio-gap)，点「下载受损样例」。将下载的文件放到解压后的 `webmrescue.js` 旁，执行以下只读命令。

```sh
node webmrescue.js --input audio-gap-1.webm --json
```

检查 `report.segments`，两段分别有 24 和 46 帧，音频合计 69 包。在 `report.gaps[0]` 中，`discontinuity.before_ms` 和 `discontinuity.after_ms` 为 1560 和 1681，第二段视频从 `resume_ms` 为 1667 的关键帧开始。可用同样的方法检查 `audio-gap-2.webm` 和 `audio-gap-mixed.webm`。CLI 只检查结构，画面与采样另见[解码验证](audio.md#分片编号齐全时的音轨断点)。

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
