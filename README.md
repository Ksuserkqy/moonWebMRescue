# WebMRescue

浏览器录屏分片上传中断后，剩余文件可能从一个视频块的中间开始。WebMRescue 先定位缺失的分片，再从可验证的关键帧位置继续读取，将缺口前后的完整片段分别导出，保留原始时间戳。

提供纯 MoonBit 恢复库、命令行工具和可复现的 VP8、透明度与 VP8 + Opus 双轨实验。丢失的画面无法补回。

## [打开在线演示](https://ksuserkqy.github.io/moonWebMRescue/)

推荐使用新版 Chrome。无需登录或准备文件。初始画面来自实际恢复的 WebM。只要点击预览，就能播放缺少 7 号分片时保留的 48 + 50 帧。点击 8 号或 0 号对比结果。页脚「保存离线版」可以下载同一份帆船演示，存到本地后直接打开。

勾选「多选」可同时移除几个分片。直接试试[缺少 03、09](https://ksuserkqy.github.io/moonWebMRescue/#missing=3,9)，应保留 3 段共 74 帧。再[保留断点前的完整帧](https://ksuserkqy.github.io/moonWebMRescue/#missing=3,9&prefix=1)，得到 86 帧。参见[全部 65,536 种缺片组合的验证方法](docs/multiple-gaps.md)。

在线版只内嵌合成帆船样例。浏览器首次访问和主动保存网页会请求 GitHub Pages。分析时文件内容留在本机。需要完全离线运行或体验双轨和透明示例时，可下载或构建下面的三样例版本。

## 离线体验

用最新版 Chrome 打开单文件演示。可从 [GitHub Actions 最近一次成功的 main 构建](https://github.com/Ksuserkqy/moonWebMRescue/actions/workflows/verify.yml?query=branch%3Amain) 下载并解压 `WebMRescue-offline`（GitHub 登录后下载），或在仓库根目录自行构建。

```sh
node tools/build-demo.mjs
```

打开 `_build/webmrescue.html`，无需启动服务器。默认缺少 7 号分片。播放两段结果，点击 8 号，保留帧数变为 86。勾选「保留断点前的完整帧」，观察结果增至 94 帧。点击 0 号和「恢复全部」，预期依次保留 0 和 110 帧。点击「查看报告」检查来源，点击片段旁的下载图标保存 WebM。可在「打开录屏」中选择一个 WebM 文件或包含 `capture.json` 的分片文件夹。页面使用和 CLI 相同的 MoonBit 库，不上传视频。详见[工作台说明](web/PRODUCT.md)。

标题旁的下拉框还能切换另外两组 Chrome 录制。两个示例也从缺少 7 号分片开始。

| 示例 | 预期结果 | 可以检查的细节 |
| --- | --- | --- |
| 双轨 | 57 帧视频，63 个音频包 | 默认静音，可用播放器的扬声器按钮开启短脉冲，报告中能看到音轨预热位置 |
| 透明 | 58 帧视频 | 方格衬底透过半透明区域可见，导出的 WebM 保留透明度附加块 |

点击「验证解码」，浏览器会为每段重新创建解码器，逐帧检查视频和透明度，对双轨样例还会检查音频采样与时间。默认帆船样例的两段应分别解出 48 和 50 帧。点击「查看明细」核对每段结果。切换缺片、策略或输入会清除上一次验证。JSON 中可选的 `decode` 单独记录解码结果，`validation` 仍只描述结构与摘要。解码成功无法证明内容与原片一致。

![帆船实录移除 7 号分片后保留两段共 98 帧的离线预览](docs/preview.png)

## 运行样例

安装 [MoonBit 工具链](https://www.moonbitlang.com/download/) 和 Node.js 24，在仓库根目录执行。默认目标为 JavaScript。以下命令仅分析样例和运行测试。

```sh
moon run .
moon test
```

[录制清单](fixtures/capture.json)预期有 5 个分片，[实际目录](fixtures/chunks/)故意缺少编号 002。编号 003 和 004 的分界还将一个视频簇的起始标记切成两半。样例共 5 秒，每秒 5 帧。

| 原始时间窗 | 处理方式 | 保留帧数 |
| --- | --- | ---: |
| 0 ≤ t < 2 秒 | 导出第 1 段 | 10 |
| 2 ≤ t < 3 秒 | 跳过不完整的视频簇 | 0 |
| 3 ≤ t < 5 秒 | 跨相邻分片识别有效起点，导出第 2 段 | 10 |

恢复过程只读清单和分片。[完整原片](fixtures/complete.webm)与两个 reference 文件供对照使用。可查阅[预期结果](fixtures/expected.json)。

## 真实浏览器录制实验

[四组 Chrome 合成录制](fixtures/chrome/)保留 MediaRecorder 原始分片边界。帆船场景共 16 个分片、110 帧。普通矩形样例共 17 个分片。第一个分片只有一个字节。完整录制可读取 70 帧，临时拿掉编号 7 后，恢复两段共 46 帧。逐个缺片测试会重新按源时间戳、压缩包摘要与原始字节检查结果。

```sh
moon run . -- --manifest fixtures/chrome/voyage/capture.json
moon run . -- --manifest fixtures/chrome/opaque/capture.json
moon build --target js --release
python3 tools/browser_check.py fixtures/chrome/voyage --all-gaps
python3 tools/browser_check.py --all-gaps
python3 tools/browser_check.py fixtures/chrome/alpha --all-gaps
```

透明矩形实录包含动态透明度。Chrome 可能在普通视频上也标记 AlphaMode，因此 `video.alpha_mode` 只反映头部声明，`clusters[].alpha` 表示已验证配对的附加块。透明录制仅支持实测的 Chrome VP8 BlockGroup 布局，每帧一个 Block 和一个 ID 为 1 的 BlockAdditional。两路 VP8 都要从关键帧起播，后续 ReferenceBlock 的原始整数必须匹配前一帧时间戳。测试额外用 libvpx 独立解码并逐帧对比透明度平面。参见 [WebM 透明度设计](https://wiki.webmproject.org/alpha-channel)。

### 带声音的 Chrome 录屏

[带同步脉冲的样例](fixtures/chrome/av/)来自 Chrome 159 的 MediaRecorder。20 个原始分片包含 70 帧 VP8 与 80 个 Opus 包。临时移除 007.bin 时，预期保留两段，各有 23 帧视频和 24 个音频包、34 帧视频和 39 个音频包。第二段从原始视频时间 2,519 ms 起播，首个音频包在 2,572 ms，保留了原有的 53 ms 时间差。

```sh
moon run . -- --manifest fixtures/chrome/av/capture.json
moon build --target js --release
python3 tools/av_check.py
```

要验证另一份完整合成录制，可使用 `python3 tools/av_check.py _build/new-av`。详见[重新录制与验收](docs/audio.md)。

该模式仅支持[实测布局与同步约束](docs/audio.md)。每段的首个视频帧必须是关键帧。连续簇可以只含音频，也可以从依赖先前画面的帧开始。断点后清空两路历史，重新找起点。双轨只保留完整簇，`--keep-prefix` 不放宽此限制。

## 分析自己的录屏

将私人数据留在本地被忽略的 `private/` 目录。命令行接受一个 WebM 文件或一份清单。默认只读。

```sh
moon run . -- --help
moon run . -- --input private/session.webm --json
moon run . -- --manifest private/capture.json
moon run . -- --manifest private/capture.json --export --out-dir private/result
```

### 从播放时间反查原始字节

在「查看报告」中输入原始毫秒数，点「定位帧来源」。默认值取自打开报告时的播放进度。网页和 CLI 都用 MoonBit 的 `frame_at`，下载的 JSON 可附带本次查询。修改输入框、关闭报告或更换录制后清除查询结果。

```sh
moon run . -- --trace-ms 2200 --json
moon run . -- --trace-ms 3150
```

`--trace-ms` 接受 0 到 2,147,483,647 之间、最多 10 位的十进制整数。JSON 中 `trace.requested_ms` 是查询时间，`trace.frame.pts_ms` 是实际命中的帧时间。输入 2,200 时，缺口内的 `trace.frame` 为 null。输入 3,150 时，应命中片段 2 的 3,000 ms 关键帧，载荷范围为 `[4:15, 4:4193)`。命令行的退出状态取决于恢复与导出结果，查询未命中不会把成功的恢复变成失败。

### 直接打开分片文件夹

在 Chrome 的离线页面中点击「打开录屏 → 选择分片文件夹」，选择包含 `capture.json` 的目录。例如选择仓库中的 `fixtures/`，应报告缺少 2 号，得到各 10 帧的两段。也可以选择 `fixtures/chrome/voyage/` 读取完整的 110 帧。目录导入会按实际文件分析，切换缺片位置的按钮仅用于内置示例。

浏览器会列出所选目录内的文件。页面只读取根目录 `capture.json` 与按清单精确匹配的分片内容，其他子目录中的同名文件不会填补缺口。文件名区分大小写。空目录不会出现在浏览器文件列表中，清单指向空子目录时会提示检查目录。若浏览器不支持选择文件夹，可使用 CLI 的 `--manifest` 选项。

### 可选的分片完整性核对

在**发送之前**，对完整、可信的源分片运行以下命令。输出是一份带 `sha256` 数组的规范化清单，仅含本项目识别的字段。命令只打印到标准输出，不写文件。已有摘要、缺片、空文件或超过 64 KiB 的新清单都会被拒绝。

```sh
moon run . -- --manifest fixtures/chrome/voyage/capture.json --print-checksummed-manifest
```

将生成的清单作为可信副本单独保存，保持分片目录的相对位置。恢复时在 CLI 指定该清单，或将它命名为 `capture.json` 后通过浏览器的目录入口打开。每个原始槽位对应一个 64 位十六进制 SHA-256 值。Node 使用内置 crypto，浏览器使用 Web Crypto。两端都在解析媒体前核对实际存在的分片。摘要不符就整片隔离，首片不符则不导出。

- `report.missing` 列出缺失或为空的分片。启用摘要时，`report.integrity.checked` 为实际核对数量，`report.integrity.mismatched` 和 `gaps[].mismatched` 标出被隔离的编号。报告不会回显摘要或路径。
- 仅凭分片当前内容重新生成摘要无法发现过去的损坏。应另行保护可信清单。摘要核对不证明清单来源，也不能证明录制时的内容可解码。未提供清单摘要时继续使用结构检查。
- 回归会翻转帆船 007.bin 的一个载荷比特。仅检查结构时仍可见 110 帧。使用原始摘要时，恢复结果与缺少 7 号时逐字节相同。用 `node --test tools/cli.test.mjs` 和 `node tools/offline.test.cjs` 复测。

### 可选保留断点前的完整块

默认只接受能确定结束位置的完整视频簇。对 Chrome 流式录制，加入 `--keep-prefix` 可在缺片或文件截断处多保留一些帧。

```sh
moon run . -- --manifest private/capture.json --keep-prefix --json
python3 tools/browser_check.py fixtures/chrome/voyage --all-gaps --keep-prefix
```

仅处理起点有连续边界证据、未声明长度且从关键帧开始的簇。逐块复核至最后一个完整块，把整段原始字节原样保留。透明帧必须保留完整 BlockGroup。缺片之后重新搜索到的第一个孤立标记不能直接启用此策略。有限长度簇、无效时间、非法保留长度或已经损坏的完整块仍会被拒绝。报告中 `keep_prefix` 表示选择的策略，`boundary: "prefix"` 标出实际保留的前缀，残留字节记为 `incomplete_tail`。若断点恰在块之间，就没有残留字节。

### 清单与报告

清单示例见 [capture.json](fixtures/capture.json)。`directory` 指向清单所在目录下的一级子目录，也可填 `.`。`pattern` 中连续的 1–10 个 N 表示最小补零位数，例如 `cam-NNN.part`。`sequence_base` 是第一个编号，`expected_count` 是包括缺片的总槽位数。清单为 UTF-8 JSON，最大 64 KiB，`mime` 可填 `video/webm`、`video/webm;codecs=vp8` 或 `video/webm;codecs=vp8,opus`。空文件视为缺片，路径越界、符号链接、非法清单或读失败会中止。

`--json` 将一份 JSON 报告写入标准输出。顶层含 `schema_version`、`validation`（`structure_only` 或 `structure_and_checksums`）、`error`、`exported`（成功写出的文件数）和 `report`（未能读取输入时为 null）。`report.segments` 逐簇列出字节来源，`report.gaps` 列出缺片与丢弃原因，未知时间字段省略。报告不含文件路径或视频载荷。退出码 0 表示至少一段通过结构检查且请求的导出完成，2 表示参数或读取错误，3 表示无有效片段，4 表示写入失败。

```sh
moon run . -- --json
moon build --target js --release
node --test tools/cli.test.mjs
```

## 一键验收

```sh
python3 tools/verify.py
```

[时钟测试](tools/decode.test.mjs)覆盖两种音频时钟、偏差过大、采样数错误和缺少解码器。在断网 Chrome 中还会对三个内置示例和 94 帧的前缀场景进行真实解码，并验证压缩数据损坏时，即使结构可读也不能标记为解码通过。

需要 MoonBit、Node.js 24、Python 3.10+、C 编译器、FFmpeg（含 libvpx）、ffprobe 和 libopus 动态库（Ubuntu 上的 libopus0）。该命令仅将视频导出到临时目录，运行格式检查、JS 全量测试、Native/Wasm/Wasm GC 核心测试、CLI 集成测试、Opus 包对照、原片 25 个时间点逐帧溯源（20 帧摘要一致，缺口内 5 帧无结果）及 54 个单视频轨与 21 个双轨 Chrome 场景、22 个双轨重新切片场景，另测 279 组多缺片组合的两种恢复策略。[GitHub Actions](.github/workflows/verify.yml) 对每个 PR 和 main 分支运行同一命令，并检查公开接口。CI 还在断网 Chrome 中运行 [浏览器测试](tools/offline.test.cjs)，对照 17 种帆船输入在两种策略下的 34 份报告与对应文件字节。安装 Chrome 和 playwright-core 1.62.1 后可在一键验收完成后运行 `node tools/offline.test.cjs` 复测。发布前 CI 还会运行 `node tools/build-demo.mjs --pages` 和 `node tools/pages.test.cjs`，核对页面只内嵌帆船的 16 个原始分片。

## 导出并复核

```sh
moon run . -- --export
python3 tools/compare.py
```

第一条命令在仓库根目录创建 recovered-1.webm 和 recovered-2.webm。导出预检整批目标，再逐个排他创建。遇到同名文件会停止，写入失败时尝试清理本批新建文件。突然断电或强制终止仍可能留下未写完的文件。重新导出前请先将上次的结果移到其他目录。

第二条命令可选，需安装 Python 3、FFmpeg 和 ffprobe。它会对两段结果做解码检查，逐帧对比时间戳和压缩数据摘要，再试一次直接拼接剩余字节的对照实验。

在 FFmpeg 9.0.2 上，本样例恢复的 20 帧均与原片一致。直接拼接后封装得到 21 帧，其中第 2 秒有一帧与原片不符。对照输入存在刻意制造的损坏，可能出现 EBML 解析错误，具体表现取决于 FFmpeg 版本。

## 与直接拼接的对照

在 52 个单缺片场景中，WebMRescue 按完整簇保留 3,082 个与原片匹配的视频包，未发现多余或不匹配的包。开启 `--keep-prefix` 后，47 个场景多恢复了共 331 个匹配包，合计 3,413 个，仍无不匹配项。FFmpeg 9.0.2 直接拼接封装保留了 3,477 个匹配包，另有 105 个无法匹配。差额中的 395 个匹配包在完整簇范围外。结果限于这些合成录制，详见[方法与取舍](docs/measurements.md)。

```sh
moon build --target js --release
python3 tools/evaluate.py
```

## 复用 MoonBit 恢复库

在同一模块的 `moon.pkg` 中导入 `"Ksuserkqy/webmrescue/rescue"`。把每个序号放在一个槽位，缺片用空字节占位。分析不会写文件。

```mbt
let plan = @rescue.recover(chunks, base=0, keep_prefix=false)
let report = plan.report
let first : Bytes? = plan.output(0)
```

已解析的清单可调用 `manifest.recover(chunks, observed=Some(digests))`。由宿主为每个存在的槽位计算 SHA-256，缺片位置传空字符串。没有预期摘要则省略 `observed`。该接口会拒绝长度不一致或摘要缺失的观测值。

[公开接口](rescue/pkg.generated.mbti)同时给出初始化数据、片段、视频簇和丢弃区的来源。字节范围左闭右开，首尾偏移分别相对于对应分片。样例第二段的范围为 `[3:900, 4:12194)`，标记的前两个字节位于 003。时间窗只使用被拒视频簇的可读时间码和下一次有效起点，无法确定的边界留空。`last_ms` 是最后一帧的时间戳，不代表播放结束时间。

### 在代码中定位一帧的原始字节

[可运行示例](examples/trace/)仅依赖纯 MoonBit 库。构建时嵌入四份实际存在的公开分片，运行时没有文件读写。

```sh
moon run examples/trace
moon run examples/trace --target wasm-gc
```

`plan.frame_at(t_ms)` 在一段的首末视频帧时间内，返回原始时间不晚于查询值的最近一帧。片段索引从 0 开始。缺口、首帧之前和末帧之后都返回 `None`。例如 2,200 ms 位于缺口，3,150 ms 命中第二段的 3,000 ms 帧。该帧的 VP8 载荷是 004 分片的 `[15, 4193)`，共 4,178 字节。透明度另有 `alpha` 范围。位置索引按含视频帧的簇保存，定位时只在命中处附近读取包。

### 不落盘读取编码包

`Recovery::packets(index)` 为指定片段创建一个独立迭代器，越界返回 `None`。数据借用已通过校验的连续区间，按需遍历，不建立全片逐帧索引。调用方持有字节视图期间，底层区间仍驻留内存。

```mbt
if plan.packets(0) is Some(packets) {
  for packet in packets {
    println("\{packet.pts_ms} ms, \{packet.payload.length()} bytes")
  }
}
```

`packet.stream` 区分 VP8 彩色帧、独立的 Alpha 帧和 Opus 包。Alpha 紧跟对应彩色帧，两者时间戳和关键帧标志一致，但解码器状态彼此独立。`media_offset` 从该段第一个 Cluster 标记开始计数，不含重建的文件头。每个包的 `source` 直接给出载荷在原始分片内的范围，可能跨越多个相邻分片。迭代器直接读取已验证的媒体范围，编辑报告数组不会改变返回内容。

## 复用 Opus 包检查器

[opus 包](opus/pkg.generated.mbti)是独立的纯 MoonBit 组件。在 `moon.pkg` 导入 `"Ksuserkqy/webmrescue/opus"`。调用 `@opus.inspect_head(data[:])` 读取版本 1、映射族 0 的单声道或双声道 OpusHead。调用 `@opus.inspect_packet(data[:])` 检查普通的非自定界 Opus 包，取得帧数、每声道 48 kHz 采样数、填充长度及空帧数。两者在不满足支持范围时返回 `None`。该检查器不解码音频。

```sh
moon test opus --deny-warn
moon build --target js --release
python3 tools/opus_check.py
```

测试遍历 256 个 TOC 值，覆盖四种分帧方式、变长帧、连续填充及 120 毫秒上限。[独立对照](tools/opus_check.py)将 3,098 组固定种子输入交给系统 libopus 和 MoonBit，比较有效性、帧数、时长、立体声标记、空帧和填充。规范依据为 [RFC 6716 §3](https://www.rfc-editor.org/rfc/rfc6716.html#section-3) 与 [RFC 7845 §5.1](https://www.rfc-editor.org/rfc/rfc7845.html#section-5.1)。

## 损坏范围回归

[系统化测试](rescue/invariants_wbtest.mbt)对三个最小有限长度簇的 111 字节媒体区穷举 6,216 个非空连续缺口。测试从原始分片和报告偏移重新取出保留字节，检查未跨缺口、时间单调、再次恢复得到相同输出。另对三类最小输入逐比特翻转，并覆盖不同分片粒度。任意位翻转可能仍构成合法压缩数据，这些测试只约束结构和来源。

这项测试发现首个 Cluster 标记只剩 1–3 字节时，原逻辑会误判整个录制头失效。现在完整校验 Info 和 Tracks 后可丢弃这段残余，在下一段连续数据内独立寻找有效关键帧。

[验收脚本](tools/verify.py)还在临时副本中清除第 3 秒关键帧的显示位。ffprobe 能读到 10 个包，却只解出 9 幅画面。分别改变 VP8 和容器的可见性标志后，恢复结果都从 4,000 ms 的下一组关键帧重新开始，后 5 帧的时间戳和载荷仍与原片相同。查询 3,000 ms 无结果。

## 实现与限制

[io.mbt](io.mbt) 读取清单或单文件，[main.mbt](main.mbt) 负责诊断和按需导出。[纯 MoonBit 核心](rescue/) 将连续分片按区间合并，校验 WebM 头、时间单位、单路 VP8 轨道及尺寸。只在确认边界后跳过已知长度的损坏元素，保留同一文件内损坏前后的独立片段。导出重建 Segment 和 Info，去掉失效索引和旧时长，保留原始视频簇。可用 `moon test rescue --target wasm-gc --deny-warn` 独立运行核心回归。

支持毫秒时间码、已知或未知长度 Cluster、单帧 SimpleBlock 或上述透明 BlockGroup、一路 VP8 视频及可选的受限 Opus 音轨。未知长度簇按子元素边界前进，遇到下一个簇、受支持的同级元数据或恰好位于完整块后的文件末尾才收束。默认在缺片处没有结束证据时整簇丢弃。报告的 `boundary` 区分 `size`、`next_cluster`、`metadata` 和 `eof`；文件末尾无法证明原录制是否还有更多内容。单视频轨每簇首块须为零偏移关键帧，同一轨的块时间戳严格递增，轨道号为 1–126。当前为内存模式，最多 65,536 个槽位、共 256 MiB。音频限上述 Chrome Opus 布局，不处理其他音轨、通用 WebM 布局或索引重建。结构通过仍可能含有损坏的压缩数据，解码与逐帧对照请按上节进行。

当前要求每个视频块对应一幅要显示的画面。检测到 [VP8 的 `show_frame=0`](https://www.rfc-editor.org/rfc/rfc6386.html#section-19.1) 或 [SimpleBlock 的 Invisible 标志](https://www.rfc-editor.org/rfc/rfc9559.html#section-10.2) 时，报告 `unsupported_invisible` 并跳过相应视频簇。隐藏帧可能被后续画面引用，不能只删除这一帧。单轨、透明度与双轨共用此限制。

实现参考 [RFC 8794](https://www.rfc-editor.org/rfc/rfc8794.html)（EBML）、[RFC 9559](https://www.rfc-editor.org/rfc/rfc9559.html)（Matroska）、[RFC 6386](https://www.rfc-editor.org/rfc/rfc6386.html)（VP8）、[W3C 录制规范](https://www.w3.org/TR/mediastream-recording/)和 [WebM 容器指南](https://www.webmproject.org/docs/container/)。

## 资源上限与停止条件

所有连续区间共用同一份计数，跨缺片搜索不会重新获得额度。超过以下任意一项时，返回诊断代码和已知缺片编号，清空待导出片段。CLI 退出码为 3，两个恢复策略都不会创建输出目录。

| 代码 | 触发条件 |
| --- | --- |
| `header_limit` | EBML 头、Info 或 Tracks 任一超过 1 MiB，或首簇前的 Segment 子元素超过 4,096 个 |
| `scan_limit` | 定位流式簇终点及解析块时，累计循环次数超过「有效输入字节数 + 1,024」与 4,194,304 中的较小值 |
| `report_limit` | 媒体区扫描超过 32,768 次顶层迭代，或丢弃记录超过 4,096 条 |
| `output_limit` | 超过 1,024 个输出片段，或需要重复写出的初始化数据合计超过 64 MiB |

这些是当前内存实现的工程限制。遇到限制不表示录屏一定损坏。可用[边界回归](rescue/limits_wbtest.mbt)核对重叠候选、密集伪标记和大头部等情况。

## 许可证

本项目采用 [MIT 许可证](LICENSE)。
