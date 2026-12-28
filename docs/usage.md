# 本地录屏恢复使用指南

[返回项目首页](../README.md) · [在线演示](https://ksuserkqy.github.io/moonWebMRescue/)

以下命令均从仓库根目录运行。

## 离线体验

从 [最新正式版](https://github.com/Ksuserkqy/moonWebMRescue/releases/latest) 下载以 `-offline.html` 结尾的文件，直接用新版 Chrome 打开。需要命令行时，下载 `-cli.zip` 并按[包内说明](cli.md)运行。也可以安装 MoonBit 与 Node.js 24，在仓库根目录自行构建。

```sh
node tools/build-demo.mjs
```

打开 `_build/webmrescue.html`，无需启动服务器。默认缺少 7 号分片。播放两段结果，点击 8 号，保留帧数变为 86。勾选「保留断点前的完整帧」，观察结果增至 94 帧。点击 0 号和「恢复全部」，预期依次保留 0 和 110 帧。点击「查看报告」检查来源，点击片段旁的下载图标保存 WebM。可在「打开录屏」中选择一个 WebM 文件或分片文件夹。页面使用和 CLI 相同的 MoonBit 库，不上传视频。详见[工作台说明](../web/PRODUCT.md)。

标题旁的下拉框还能切换另外两组 Chrome 录制。两个示例也从缺少 7 号分片开始。

| 示例 | 预期结果 | 可以检查的细节 |
| --- | --- | --- |
| 双轨 | 57 帧视频，63 个音频包 | 默认静音，可用播放器的扬声器按钮开启短脉冲，报告中能看到音轨预热位置 |
| 透明 | 58 帧视频 | 方格衬底透过半透明区域可见，导出的 WebM 保留透明度附加块 |

点击「验证解码」，浏览器会为每段重新创建解码器，逐帧检查视频和透明度，对双轨样例还会检查音频采样与时间。默认帆船样例的两段应分别解出 48 和 50 帧。点击「查看明细」核对每段结果。切换缺片、策略或输入会清除上一次验证。JSON 中可选的 `decode` 单独记录解码结果，`validation` 仍只描述结构与摘要。解码成功无法证明内容与原片一致。

## 分析自己的录屏

将私人数据留在本地被忽略的 `private/` 目录。命令行接受 WebM 文件、清单或原始编号范围明确的分片目录。默认只读。

```sh
moon run . -- --help
moon run . -- --input private/session.webm --json
moon run . -- --manifest private/capture.json
moon run . -- --manifest private/capture.json --export --out-dir private/result
```

### 只有编号分片时

```sh
moon run . -- --chunks fixtures/chunks --range 0:4 --trace-ms 3150
moon run . -- --chunks private/parts --range 41:45 --export --zip --out-dir private/bundle
```

`--chunks` 选择直接放置分片的目录，`--range` 必须给出录制时的首号和末号，两个端点都包含在内。例如 `cam-41.part`、`cam-42.part`、`cam-44.part`、`cam-45.part` 配合 `41:45`，中间会保留缺片 43。若原本还有 40 号首片，请填 `40:45`。首片丢失后会停止导出。

- 至少两个同一录制的 `.bin` 或 `.part` 文件，编号用 1 至 10 位十进制数字，位于扩展名前。前缀、扩展名和补零规则必须一致。文件名不以点开头，前缀不能含清单占位符大写 N。不会递归读取子目录或把多个 WebM 当作分片。
- 不接受重复编号、多组文件、与已见编号冲突的范围、超过 65,536 个槽位或末号大于 2,147,483,646。没有可信摘要时仅做结构检查。目录已有 `capture.json` 时用 `--manifest`。编号识别不会修改目录或创建清单。
- 最低和最高的现存编号无法证明录制边界。以帆船样例为例，`0:15` 能确认末尾的完整块并保留 110 帧。用同一组文件模拟原本还有一片的 `0:16`，末片 16 缺失，默认保留 108 帧，最后一个簇记为 `unconfirmed_end`。请根据录制时的记录填写，无法确定范围时先核实来源。

### 相邻画面查询

```sh
moon run . -- --around-ms 2200
moon run . -- --around-ms 3000 --json
```

`--around-ms N` 查询原始时间轴上严格早于、精确命中、严格晚于 N 毫秒的最近保留画面。JSON 顶层含 `requested_ms` 和 `frame_window`。后者仅在有对应画面时返回 `before`、`exact`、`after` 字段，帧来源与 `--trace-ms` 一致。两侧可以分属不同片段。可指定输入、`--keep-prefix` 和 `--json`。此模式只读，不与其他查询或导出同用。

五秒样例的 2200 毫秒没有画面。前一帧在 1800 毫秒，后一帧在 3000 毫秒。前一帧的持续时间未知，两帧时间戳相减得到 1200 毫秒，不能据此认定丢失了 1200 毫秒。报告中有边界证据的跳过时间窗为 [2000, 3000) 毫秒。若查 3150 毫秒，所在片段的前后两帧为 3000 和 3200。此时也没有精确命中，`--trace-ms 3150` 仍会返回该片段内最近的 3000 毫秒帧。

### 逐片评估丢失影响

网页上打开示例或分片目录，点击「逐片对照」。按增量、完整簇保留帧数或分片编号排序。深绿表示完整簇，浅绿表示额外保留的画面。示例始终用完整内嵌数据做对照，点一行会清除先前的多选并应用该行，优先预览帧数更多的策略。真实目录保留实际缺口，只读展示，不改动当前播放与导出。单个文件没有分片边界，不提供此功能。下载的 JSON 只含编号、计数和诊断，格式与下面的 CLI 相同。

```sh
moon run . -- --manifest fixtures/chrome/voyage/capture.json --loss-profile
moon run . -- --chunks fixtures/chunks --range 0:4 --loss-profile --json
```

以现有输入为基准。每次只把一个现存分片临时置空，比较完整簇与保留前缀两种策略，然后还原再模拟下一片。用于排查上传链路中的关键分片，或复核录制方式改变后损坏范围是否缩小。对已有缺口的输入，之前丢失的位置始终保持缺失。结果不能预测找回丢失数据后的画面。

成功时 JSON 顶层含 `schema_version` 和 `loss_profile`。后者含原缺片 `missing`、当前两种基准 `whole` 和 `prefix`、试验数组 `trials`。每行的 `chunk` 是实际编号。两种结果各自列出帧数、片段数、音频包数及可选错误码。调用方应先检查错误码，达到资源上限不能解释为视频全部丢失。正常耗时与分片数和总字节数的乘积相关。

只允许搭配输入参数和 `--json`。至少两个非空分片，最多 64 个槽位，现存总字节数 × 非空片数 × 2 不超过 512 MiB。超出仅限制此模拟，普通恢复仍可使用。提供分片摘要时先核验，摘要不符则退出。两种策略均无法恢复基准时也停止。每次模拟只验结构，不解码或导出。

### 将所有片段和报告打包

网页的「下载 ZIP」在恢复结果右上方。报告包含打包时已经完成的解码检查。需要某帧的证据时，先在报告中定位，关闭后直接打包。恢复策略、缺片选择或输入改变后，旧结果作废。没有可恢复片段时仍可查看和单独下载诊断报告。

```sh
moon run . -- --manifest private/capture.json --export --zip --out-dir private/bundle --trace-ms 3150 --json
```

只创建 `private/bundle/webmrescue.zip`，里面依次为各段独立的 `recovered-N.webm` 和 `webmrescue.json`。按序号与报告里的片段一一对应。包内报告和命令行的 JSON 相同，包含本次可选的定位结果。`--zip` 必须配合 `--export`。缺少有效片段时不写出，遇到同名文件或链接时停止。普通写入失败会尝试撤回本次新建的文件。

ZIP 直接存放视频字节，不转码、不加密。包里的固定名称和报告不含本地路径。媒体本身可能包含敏感画面、声音和轨道信息，请妥善保管。单独分享诊断时可以只使用 JSON 报告。

### 从播放时间反查原始字节

在「查看报告」中输入原始毫秒数，点「定位帧来源」。默认值取自打开报告时的播放进度。网页和 CLI 都用 MoonBit 的 `frame_at`，下载的 JSON 可附带本次查询。关闭报告后点「下载 ZIP」，包内报告会保留本次定位。修改输入框、重新打开报告或更换录制后清除查询结果。

```sh
moon run . -- --trace-ms 2200
moon run . -- --trace-ms 2200 --json
moon run . -- --trace-ms 3150
```

`--trace-ms` 接受 0 到 2,147,483,647 之间、最多 10 位的十进制整数。JSON 中 `trace.requested_ms` 是查询时间，`trace.frame.pts_ms` 是实际命中的帧时间。输入 2,200 时，缺口内的 `trace.frame` 为 null。输入 3,150 时，应命中片段 2 的 3,000 ms 关键帧，载荷范围为 `[4:15, 4:4193)`。命令行的退出状态取决于恢复与导出结果，查询未命中不会把成功的恢复变成失败。

文本报告显示原始分片号、片内字节偏移和跳过原因。用上面的第一条命令可看到以下三行，省略其他输出。

```text
  视频簇被截断（truncated_cluster），跳过 [1:6375, 1:6725)，共 350 字节
  未识别为完整元素（unframed_bytes），跳过 [3:0, 3:900)，共 900 字节
2200 ms 位于跳过的时间窗 [2000 ms, 3000 ms)，没有保留帧。
```

只有已知时间窗的两端时，命令行才将查询归入该缺口。第一段的末帧时间是 1800 ms，无法推断这帧会显示多久。查 1801 ms 仅报告超出保留帧范围。查 3000 ms 已经能命中第二段。缺少首片时，命令行会提示找回同一次录制的首片，保留 `missing_header` 错误码并停止导出。

### 直接打开分片文件夹

在 Chrome 的离线页面中点击「打开录屏 → 选择分片文件夹」，选择包含 `capture.json` 的目录。例如选择仓库中的 `fixtures/`，应报告缺少 2 号，得到各 10 帧的两段。也可以选择 `fixtures/chrome/voyage/` 读取完整的 110 帧。目录导入会按实际文件分析，切换缺片位置的按钮仅用于内置示例。

没有清单时，直接选择 `fixtures/chunks/`，应看到 4 个文件，编号从 0 到 4。首号为 0，末号填 4，再点「确认并分析」。得到与上一级清单相同的结果。首号大于 0 时需要手动填写两个端点。页面仅根据现存文件名提示范围，末号始终需要明确填写。请确认属于同一次录制，范围包含全部缺失编号。

浏览器会列出所选目录内的文件。有 `capture.json` 时按清单读取，清单无效时停止。没有清单时先检查文件名，确认范围后才读取匹配分片。取消确认不读取媒体。无论使用哪种入口，其他子目录中的同名文件不会填补缺口。文件名区分大小写。空目录不会出现在浏览器文件列表中，清单指向空子目录时会提示检查目录。若浏览器不支持选择文件夹，可使用 CLI 的 `--manifest` 或 `--chunks` 选项。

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

仅处理起点有连续边界证据、未声明长度且能回溯到本段关键帧的簇。逐块复核至最后一个完整块，把整段原始字节原样保留。透明帧必须保留完整 BlockGroup。缺片之后重新搜索到的第一个孤立标记不能直接启用此策略。有限长度簇、无效时间、非法保留长度或已经损坏的完整块仍会被拒绝。报告中 `keep_prefix` 表示选择的策略，`boundary: "prefix"` 标出实际保留的前缀，残留字节记为 `incomplete_tail`。若断点恰在块之间，就没有残留字节。

### 清单与报告

清单示例见 [capture.json](../fixtures/capture.json)。`directory` 指向清单所在目录下的一级子目录，也可填 `.`。`pattern` 中连续的 1–10 个 N 表示最小补零位数，例如 `cam-NNN.part`。`sequence_base` 是第一个编号，`expected_count` 是包括缺片的总槽位数。清单为 UTF-8 JSON，最大 64 KiB，`mime` 可填 `video/webm`、`video/webm;codecs=vp8` 或 `video/webm;codecs=vp8,opus`。空文件视为缺片，路径越界、符号链接、非法清单或读失败会中止。

`--json` 将一份 JSON 报告写入标准输出。顶层含 `schema_version`、`validation`（`structure_only` 或 `structure_and_checksums`）、`error`、`exported`（成功导出的视频段数，打包时不计 JSON）和 `report`（未能读取输入时为 null）。`report.segments` 逐簇列出字节来源，`report.gaps` 列出缺片与丢弃原因，未知时间字段省略。报告不含文件路径或视频载荷。退出码 0 表示至少一段通过结构检查且请求的导出完成，2 表示参数或读取错误，3 表示无有效片段，4 表示写入失败。

```sh
moon run . -- --json
moon build --target js --release
node --test tools/cli.test.mjs
```

## 导出并复核

```sh
moon run . -- --export
python3 tools/compare.py
```

第一条命令在仓库根目录创建 recovered-1.webm 和 recovered-2.webm。导出预检整批目标，再逐个排他创建。遇到同名文件会停止，写入失败时尝试清理本批新建文件。突然断电或强制终止仍可能留下未写完的文件。重新导出前请先将上次的结果移到其他目录。

第二条命令可选，需安装 Python 3、FFmpeg 和 ffprobe。它会对两段结果做解码检查，逐帧对比时间戳和压缩数据摘要，再试一次直接拼接剩余字节的对照实验。

在 FFmpeg 9.0.2 上，本样例恢复的 20 帧均与原片一致。直接拼接后封装得到 21 帧，其中第 2 秒有一帧与原片不符。对照输入存在刻意制造的损坏，可能出现 EBML 解析错误，具体表现取决于 FFmpeg 版本。
