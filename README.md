# WebMRescue

[**打开缺片演示**](https://ksuserkqy.github.io/moonWebMRescue/) · [**试一次音频丢包**](https://ksuserkqy.github.io/moonWebMRescue/#audio-gap) · [下载正式版](https://github.com/Ksuserkqy/moonWebMRescue/releases/latest) · [Mooncakes](https://mooncakes.io/docs/Ksuserkqy/webmrescue) · [90 秒复现](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/demo.md) · [验收清单](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md#验收清单) · [使用指南](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/usage.md) · [MoonBit API](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/library.md) · [English](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/quickstart.en.md)

[![Verify](https://github.com/Ksuserkqy/moonWebMRescue/actions/workflows/verify.yml/badge.svg?branch=main)](https://github.com/Ksuserkqy/moonWebMRescue/actions/workflows/verify.yml?query=branch%3Amain) · [MIT](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/LICENSE)

浏览器录屏上传到一半丢了几片，哪些画面还能独立播放？WebMRescue 用 **MoonBit** 从仍然存在的 WebM 字节中提取可独立起播的片段，保留原始时间戳。你可以追查任意保留帧来自哪个分片、哪段字节。缺失的内容不会被猜补。

## 少一个音频包，会丢掉几帧画面？

[打开受损样例](https://ksuserkqy.github.io/moonWebMRescue/#audio-gap)，点「断点对照」。左边是 FRAME 23，右边是独立解码的 FRAME 24。两边的音频包相隔 121 毫秒，画面仍然连续。**同一个受损文件，v0.7.1 留下 58 帧，v0.8.0 保留全部 70 帧。** 缺失的音频包仍然缺失。

再试[少两包音频](https://ksuserkqy.github.io/moonWebMRescue/#audio-gap=2)，三段仍有 70 帧。换成[音画都缺](https://ksuserkqy.github.io/moonWebMRescue/#audio-gap=mixed)，只剩 68 帧。点「下载受损样例」，可以把同一份文件交给[命令行独立复核](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/cli.md#复核网页上的受损样例)。

[查看断点截图](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/audio-gap.png) · [检查重启条件和六组实验](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/audio.md#分片编号齐全时的音轨断点)

## 用备份找回 12 帧

在[帆船演示](https://ksuserkqy.github.io/moonWebMRescue/)中点时间线旁的**备份补片**。模拟缓存里有四个文件，其中两份都像是 07 号，但第一份有一个比特损坏。浏览器在本机核对录制时保存的 SHA-256，MoonBit 选中第四份，原来的两段 98 帧连成一段 110 帧。点击「查看 00:03.352 画面」进入原先的缺口，再点「验证解码」。随时可撤回。

[补片截图](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/backup.png) · [再试同时缺 03、09 号](https://ksuserkqy.github.io/moonWebMRescue/#missing=3,9) · [逐帧对照方法](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md#核对发布附件)

## 先试一次缺片

[打开帆船录屏](https://ksuserkqy.github.io/moonWebMRescue/)，直接播放缺少 07 号分片后的两段画面。点橙色斜纹，逐帧核对中断前后。退出后点击编号切换缺片位置，再点「验证解码」。点「下载 ZIP」可一次保存全部视频段和验证报告。推荐用新版 Chrome，无需登录或上传文件。

[![缺少 07 号时，帆船录屏保留 48 和 50 帧，斜纹标出被跳过的区间](https://raw.githubusercontent.com/Ksuserkqy/moonWebMRescue/main/docs/preview.png)](https://ksuserkqy.github.io/moonWebMRescue/)

| 打开场景 | 默认可保留 | 可以继续试的操作 |
| --- | --- | --- |
| [缺 07 号](https://ksuserkqy.github.io/moonWebMRescue/) | 48 + 50 帧 | 播放第二段，从原始时间 4.188 秒开始 |
| [缺 08 号](https://ksuserkqy.github.io/moonWebMRescue/#missing=8) | 86 帧 | 勾选「保留断点前的完整帧」，得到 94 帧 |
| [同时缺 03、09 号](https://ksuserkqy.github.io/moonWebMRescue/#missing=3,9) | 12 + 24 + 38 帧 | 查看报告，输入 3000 毫秒，定位到 06 号分片的 2933 毫秒帧 |
| [缺少首片](https://ksuserkqy.github.io/moonWebMRescue/#missing=0) | 0 帧 | 无可信录制头时停止导出。点「恢复全部」得到 110 帧 |

网页只内嵌合成帆船和音频晚到两份样例。初次访问和点击「保存离线版」会请求 GitHub Pages。恢复和预览在浏览器本机进行。需要另一份音画同步录制与透明样例时，请使用下方完整离线版。

### 中断前后分别是什么画面

点两段之间的「断点对照」或时间线的橙色斜纹。左边是 3.281 秒的预测帧，从 2.513 秒的关键帧开始解码。右边是 4.188 秒重新起播的关键帧。点两边各自的箭头逐帧查看，或将焦点放在箭头上用方向键移动。每一侧都停在自己的片段边界。可按需保存原分辨率 PNG，图像不含音频或界面文字。

[对照截图](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/edges.png) · [独立验证方法与边界](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md#断点画面验证)

### 看看多保留的 12 帧

打开[帆船样例](https://ksuserkqy.github.io/moonWebMRescue/)，点「逐片对照」再选 12 号。两种策略分别保留 86 和 98 帧。播放器会定位到新增画面的第一帧（5.022 秒）。在报告里查 5022 毫秒，关闭前缀策略后再查一次，观察差异。对照图只做结构检查，可用「验证解码」逐帧复核当前结果。

[查看前六项对照图](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/comparison.png) · [复现 FFmpeg 逐帧比对](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md#核对发布附件)

### 开头有画面，为什么听不到声音？

打开[音频晚到示例](https://ksuserkqy.github.io/moonWebMRescue/#late-audio)，点「验证解码」。前 10 幅画面没有对应的音频包。点「首包」会停在 658 毫秒，点「预热结束」会停在 775 毫秒。展开报告可核对首包来自 001 号分片的 `[4775, 5734)`。

同一份 Chrome 录制，旧版丢掉了开头 12 帧。现在 70 帧画面和 70 个音频包都能保留。[查看音轨截图](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/late-audio.png) · [复核原始压缩包、像素和 201,600 个采样](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/audio.md#首包晚到)

## 直接下载

[GitHub Releases](https://github.com/Ksuserkqy/moonWebMRescue/releases/latest) 提供以下文件，均可免登录下载。

- **离线网页**　用新版 Chrome 打开 `-offline.html`，可切换帆船、音画同步、音频晚到和透明画布四个合成样例，无需启动服务器。
- **命令行**　解压 `-cli.zip`，进入含有 `webmrescue.js` 的目录，用 Node.js 24 运行 `node webmrescue.js`。包内附[五秒缺片样例与操作说明](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/cli.md)，无需安装 MoonBit。
- **校验文件**　把 `SHA256SUMS.txt` 和两个下载文件放在同一目录，可用 `shasum -a 256 -c SHA256SUMS.txt` 核对。

## 在 MoonBit 项目中安装

已安装 `moonc` 1.0.0-rc3 或更高版本时，在现有项目根目录添加 [Ksuserkqy/webmrescue](https://mooncakes.io/docs/Ksuserkqy/webmrescue)。

```sh
moon add Ksuserkqy/webmrescue@0.7.1
```

在调用方的 `moon.pkg` 导入 `"Ksuserkqy/webmrescue/rescue"`。只检查 Opus 包时可单独导入 `"Ksuserkqy/webmrescue/opus"`。库没有第三方模块依赖，支持 JavaScript、Native、Wasm 和 Wasm GC。

[可复制的最小程序](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/MOONCAKES.md)内含蓝色和橙色两帧 VP8。按 12、10 的顺序传入分片，确认原始范围为 10 到 12。程序应报告 11 号缺失，得到从 0 和 1000 毫秒开始的两段，1000 毫秒的画面来自 12 号。查询 500 毫秒可找到两侧画面，精确命中为空。无需下载媒体或安装 FFmpeg。

## 从源码运行

安装 [MoonBit 工具链](https://www.moonbitlang.com/download/) 和 Node.js 24。运行 `moon version --all` 查看 `moonc` 一行，要求至少为 `1.0.0-rc3`。旧版可用 `moon upgrade` 升级。默认目标为 JavaScript，运行恢复无需 FFmpeg。

```sh
git clone https://github.com/Ksuserkqy/moonWebMRescue.git
cd moonWebMRescue
moon version --all
moon check --target all --deny-warn
moon run .
moon run . -- --trace-ms 2200
moon run . -- --around-ms 2200
moon run . -- --trace-ms 3150
moon run examples/trace --target wasm-gc
moon test --deny-warn
node tools/build-demo.mjs
```

- 默认读取[五秒样例](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/fixtures/capture.json)。002 刻意缺失，003 和 004 之间切开了簇标记。应跳过 [2000, 3000) ms，保留各 10 帧的两段。查询 2200 ms 会显示缺口，命令行还会列出 001 末尾的 350 字节和 003 开头的 900 字节为何被跳过。查询 3150 ms 命中 3000 ms 关键帧，载荷位于 004 的字节区间 [15, 4193)。
- `--around-ms 2200` 会列出前一帧（1800 ms）与后一帧（3000 ms）。中间没有精确命中。两帧相隔 1200 ms，已确认跳过的时间窗为 1000 ms。两者的区别见[相邻画面查询](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/usage.md#相邻画面查询)。
- 用 Chrome 打开 `_build/webmrescue.html`。双轨样例缺少 07 号时保留 57 帧与 63 包音频，透明样例保留 58 帧及其透明度平面。

### 快速验收

另装 Python 3.10+ 和 C 编译器后，在仓库根目录运行下列命令。无需安装 FFmpeg。

```sh
python3 tools/verify.py --quick
```

[三平台 CI](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/.github/workflows/verify.yml) 在 Linux、macOS 和 Windows 上检查版本与格式，运行四个目标的调试和发布模式测试，构建 CLI，运行两个示例并核对缺片、时间窗和帧来源。成功时末行包含 `10 + 10 frames, 3150 ms -> 004[15:4193]`。[完整验收](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md)另核对导出的编码数据和实际解码结果。

### 丢哪一片影响最大

```sh
moon run . -- --manifest fixtures/chrome/voyage/capture.json --loss-profile
moon run . -- --loss-profile --json
```

第一条将 16 个分片逐一临时移除。丢失 12 号时，两种策略分别保留 86 帧和 98 帧。丢失 0 号时，两者都无法起播。第二条从已有缺口的五秒样例开始，2 号始终缺失，再丢 4 号只剩 10 帧。可换成自己的分片清单或编号目录。结果只反映结构检查，原件不会被改动。[实验条件与上限](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/usage.md#逐片评估丢失影响)

### 处理自己的录屏

把私人文件放进 Git 忽略的 `private/`。网页可选择 WebM 文件、含 `capture.json` 的目录或一组编号分片。CLI 默认只读，仅显式指定 `--export` 才生成视频，遇到重名文件停止。

```sh
moon run . -- --input private/session.webm --json
moon run . -- --chunks fixtures/chunks --range 0:4 --json
moon run . -- --manifest private/capture.json --keep-prefix --json
moon run . -- --manifest private/capture.json --export --out-dir private/result
moon run . -- --manifest private/capture.json --export --zip --out-dir private/bundle
```

手里只有编号分片时，在「打开录屏」中选择 `fixtures/chunks/` 即可试用。确认首号为 0，末号填 4，再点「确认并分析」。命令行可用 [`--chunks DIR --range 首号:末号`](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/usage.md#只有编号分片时) 指定原始范围，包含所有缺失编号。示例的 `0:4` 一共五个槽位。请用录制记录确认两端，避免把实际丢失的末片当成正常结束。

需要一次保存全部结果时，`--export --zip` 只生成 `webmrescue.zip`。其中每个 `recovered-N.webm` 都能单独打开，`webmrescue.json` 记录来源和跳过的时间窗。ZIP 未加密，含实际录屏内容。

[使用指南](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/usage.md)说明编号、空槽、分片 SHA-256、报告字段和退出码。若在传输前保存可信摘要，还能隔离结构看似正常但内容已经改变的分片。MoonBit 应用也能在[自己的 JSON 文档中嵌入清单](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/library.md#复用-moonbit-恢复库)，复用同一套字段校验。

### 从改名备份找回缺片

在网页打开含可信 SHA-256 清单的分片文件夹，点「选择备份」一次选取多个文件。也可以通过 CLI 指定一批备份文件，按内容找回缺失或损坏的整片。文件名和顺序都可以改变。没有匹配的编号继续隔离。操作只在内存里进行，原件保持不变。

```sh
moon run . -- --manifest private/capture.json --backup private/a.part --backup private/b.bin --json
```

使用自己的路径，也可以在仓库里运行[离线复现实验](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/library.md#从备份找回缺片)。测试会临时移走帆船首片并改动 07 号中的一个比特，再用改名的备份找回这两片，核对 110 帧视频的完整输出。

## 音频晚到，开头的画面还能保留吗？

[这次 Chrome 录制](https://github.com/Ksuserkqy/moonWebMRescue/tree/main/examples/late-audio/)从 0 毫秒开始有画面，首个 Opus 包在 658 毫秒。v0.6.0 从 832 毫秒重新起播，只留下 58 帧。现在保留全部 70 帧和 70 个音频包，音频仍从 658 毫秒开始。只允许录制开头连续的画面等待首个音频包，最多 1 秒。经过缺片或损坏后仍执行 180 毫秒限制。[完整规则和对照方法](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/audio.md)

```sh
moon run . -- --manifest examples/late-audio/capture.json --trace-ms 0
moon build --target js --release
python3 tools/startup_check.py
```

### 编号没缺，音频中间却断了

从同一份合成录制中移除装有 1,622 毫秒音频包的完整簇。单文件仍能读出每个元素，但相邻 Opus 包从 1,560 毫秒跳到 1,681 毫秒。旧版等到 2,499 毫秒才继续保留画面。现在可从 1,667 毫秒的独立关键帧重新起播，前后共保留 70 帧、69 个音频包。两段各自验证预热，时间不改写。

执行 `moon build --target js --release` 和 `python3 tools/audio_gap_check.py` 可复现[六组音轨断点实验](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/audio.md#分片编号齐全时的音轨断点)。报告记录包间隔，不能据此推断遗失了多少原始内容。

## 怎样判断恢复质量

**结构可读、能解码、与原片一致是三个不同问题。** MoonBit 检查边界、轨道、相邻依赖与关键帧。页面可逐段调用 WebCodecs 解码。对照实验另用 FFmpeg、ffprobe 和 libopus，按原始时间与编码载荷核对结果。恢复入口只接收实际存在的分片和空槽。

| 实验 | 验收证据 |
| --- | --- |
| [原始五秒样例](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md) | 20 个保留帧的时间与压缩数据一致，缺口内 5 个查询均无命中 |
| [备份补片](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/library.md#从备份找回缺片) | 216 种分片状态组合。发布时另用帆船样例对照补回 07 号后的全部 110 帧，核对原始时间、编码数据与解码图像 |
| [导出占用](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md#单文件导出内存) | 本机 1,200 帧单文件实验中，Node 峰值内存中位数从 199.5 MiB 降到 102.0 MiB，导出报告和视频一致 |
| [分片目录的内存](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md#分片目录的内存) | 本机 64 片齐全时，合并优化使 Node 峰值内存中位数下降 23.2%。缺 25、41 号时下降 10.7%，3 段共 1,022 个包与原片匹配 |
| [跨簇预测帧](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md#跨簇预测帧) | 6 秒录屏含 12 个簇、3 个关键帧，完整保留 60 帧。逐簇移除后只从独立关键帧恢复，13 组共核对 630 帧及解码图像 |
| [52 个单缺片场景](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/measurements.md) | 前缀模式有 3,413 个匹配包，未发现不匹配。FFmpeg 9.0.2 直接拼接封装有 3,477 个匹配包和 105 个不匹配包 |
| [16 个分片的全部组合](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/multiple-gaps.md) | 65,536 个组合分别运行两种策略，累计 1,630,208 次编码包检查全部匹配 |
| [双轨与同步](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/audio.md) | 固定录制的 35 个输出段核对 1,203 个视频包与 1,357 个音频包。每段从第三个音频包起逐样本核对 PCM |

这些计数来自固定合成录制，同一帧会在不同实验中重复出现。结果不能用来估计其他录屏的恢复率。没有可信原始数据时，解码通过也无法证明内容与原片相同。

```sh
python3 tools/verify.py
python3 tools/gap_matrix.py --full
```

第一条覆盖 JS、Native、Wasm、Wasm GC，验证 CLI、独立解码和 279 组缺片组合。第二条穷举帆船样例。[核心库覆盖率](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md#核心库覆盖率)在每次 CI 的运行摘要中按文件列出。需另装 Python 3.10+、C 编译器、FFmpeg（含 libvpx）、ffprobe 和 libopus。[验收说明](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/validation.md)提供分步命令和浏览器复测方法。每个 PR 都会运行 [CI](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/.github/workflows/verify.yml)，仅主分支通过后发布演示。

## 复用与边界

[rescue](https://github.com/Ksuserkqy/moonWebMRescue/tree/main/rescue/) 和 [opus](https://github.com/Ksuserkqy/moonWebMRescue/tree/main/opus/) 是纯 MoonBit 库。前者负责连续区间、容器校验、切段、来源和按需导出，后者可独立检查 Opus 包。浏览器和命令行共享恢复库。[跨目标示例](https://github.com/Ksuserkqy/moonWebMRescue/tree/main/examples/trace/)按 4、1、0、3 的顺序收到分片。将原始范围 0 到 4 传给 `recover_numbered`，库会保留 2 号缺口并拒绝重号或越界输入。测试将 65 种到达情况分别按两种策略与手工排好空槽的结果对照，检查报告、输出字节和帧来源。

```mbt
let plan = @rescue.recover(chunks, base=0, keep_prefix=false)
let frame = plan.frame_at(3150)
let first : Bytes? = plan.output(0)
```

支持毫秒时间基、已知或未知长度 Cluster、单路 VP8、实测的透明 BlockGroup 或受限的 Chrome VP8 + Opus 双轨布局。相邻的单轨 VP8 簇可延续预测帧，遇到缺片或损坏须从关键帧重新开始。双轨保留预热包，起点附近的声音可能与连续解码有差异。当前内存模式上限 256 MiB、65,536 个槽位。录制头的版本字段重复或自相矛盾时，报告 `invalid_ebml` 并停止导出。遇到隐藏参考帧时跳过该簇。暂不支持 VP9、AV1、任意 WebM 布局或索引重建。[接口、资源限制与格式依据](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/library.md)列出具体约束。

如果录屏在写入尾部索引时中断，已确认元素边界上的 Cues、Tags 或 SeekHead 标记可以界定前一个流式视频簇的结束位置。索引不完整或长度无效时，隔离本连续区间的残余字节，避免把元数据中的图像误当作正片。可用 `moon test rescue/clusters_wbtest.mbt` 复测。

## 开发记录与许可

[版本记录](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/CHANGELOG.md) · [实现取舍与 AI 协作](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/engineering.md) · [提交可复现问题](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/CONTRIBUTING.md) · [合成样例来源](https://github.com/Ksuserkqy/moonWebMRescue/tree/main/fixtures/chrome/)

本项目采用 [MIT 许可证](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/LICENSE)，可在 [OSI](https://opensource.org/license/mit) 查阅许可文本。容器与编码检查的[规范来源](https://github.com/Ksuserkqy/moonWebMRescue/blob/main/docs/library.md)见库文档。命令行下载包和离线网页保留 MoonBit 核心库的 LICENSE 与 NOTICE。FFmpeg、ffprobe、libopus 用于生成合成输入或独立验收，发布包不附带这些工具。
