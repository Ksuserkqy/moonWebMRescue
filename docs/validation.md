# 复现实验与验收

[返回项目首页](../README.md) · [在线演示](https://ksuserkqy.github.io/moonWebMRescue/)

初次复测请先安装 Git、[MoonBit](https://www.moonbitlang.com/download/)、Node.js 24、Python 3.10+ 和 C 编译器。已有仓库可从项目根目录直接进入[快速验收](#快速验收)。

## 验收清单

使用同一份源码复测。先用 `git rev-parse HEAD` 记录提交，在 [Actions](https://github.com/Ksuserkqy/moonWebMRescue/actions/workflows/verify.yml) 中打开该提交对应的运行。复测正式版可在新目录执行以下命令。

```sh
git clone --branch v0.8.0 --depth 1 https://github.com/Ksuserkqy/moonWebMRescue.git
cd moonWebMRescue
git rev-parse HEAD
moon version --all
moon run . -- --trace-ms 2200
moon run . -- --trace-ms 3150
python3 tools/verify.py --quick
```

| 核对项 | 从哪里复查 | 判定依据 |
| --- | --- | --- |
| 1. 语言和编译器 | [核心库](../rescue/) · [Opus](../opus/) · [版本检查](../tools/test_toolchain.py) | 恢复逻辑由 MoonBit 实现。检查 `moonc` ≥ `1.0.0-rc3`，较早版本会停止验收 |
| 2. 公开仓库与记录 | [提交](https://github.com/Ksuserkqy/moonWebMRescue/commits/main/) · [多缺片 Issue](https://github.com/Ksuserkqy/moonWebMRescue/issues/23) · [合并的 PR](https://github.com/Ksuserkqy/moonWebMRescue/pulls?q=is%3Apr+is%3Amerged) · [更新记录](../CHANGELOG.md) | 在未登录环境克隆，核对提交和改动说明 |
| 3. 核心功能 | [模块职责](engineering.md) · [支持边界](library.md#实现与限制) | 故意缺少 002，并把簇标记拆在 003 和 004 之间。输出两段各 10 帧 |
| 4. 安装和使用 | [项目说明](../README.md) · [使用指南](usage.md) | 在新检出的目录运行上方命令。2200 ms 无帧，3150 ms 命中 3000 ms 关键帧 |
| 5. 持续集成 | [Verify 工作流](../.github/workflows/verify.yml) | 检查、构建和测试覆盖 Linux、macOS 和 Windows。主分支通过后部署演示 |
| 6. 可运行示例 | [源码示例](../examples/trace/) · [独立应用](../MOONCAKES.md) | `moon run examples/trace --target wasm-gc` 可见 004 号分片中 4178 字节的帧载荷 |
| 7. 核心路径测试 | [完整验收](#一键验收) · [覆盖率](#核心库覆盖率) · [多缺片](multiple-gaps.md) | 验证错误输入、丢失、恢复、定位和导出。独立对照时间戳、载荷、画面与音频 |
| 8. Mooncakes | [公开模块](https://mooncakes.io/docs/Ksuserkqy/webmrescue) · [安装复测](#验证发布包) | `python3 tools/check_package.py --registry` 在新应用中安装指定版本，四个目标均运行示例 |
| 9. 许可 | [MIT 原文](../LICENSE) · [OSI 条目](https://opensource.org/license/mit) · [样例来源](../fixtures/chrome/) | 项目与库包包含 MIT 许可。分发的 CLI 和离线页面另附 MoonBit 核心库的 LICENSE 和 NOTICE |

完整对照录制只用于独立验收。恢复程序只读取清单与实际分片，不能把缺失帧补回。便于复核的原始证据包括 001 末尾的 350 字节、003 开头的 900 字节，以及重新起播关键帧的载荷范围 `[4:15, 4:4193)`。

跨平台检查参考 [abc2midi 的 CI 流程](https://github.com/Milky2018/abc2midi/blob/316a1e7c4390df7617de634b6dbe50d93ce9af64/.github/workflows/stable_check.yml)（[Apache-2.0](https://github.com/Milky2018/abc2midi/blob/316a1e7c4390df7617de634b6dbe50d93ce9af64/LICENSE)），对照三个操作系统和两种构建模式。项目未引入该仓库的源码或媒体素材。WebM 的恢复正确性由本项目的分片、时间戳、编码包和独立解码实验验证。

## 快速验收

安装 MoonBit、Node.js 24、Python 3.10+ 和 C 编译器。用 `moon version --all` 查看 `moonc` 一行，低于 `1.0.0-rc3` 时请先运行 `moon upgrade`。命令行工具 `moon` 的日期版本不代表编译器版本。

```sh
python3 tools/verify.py --quick
```

Linux、macOS、Windows 的 CI 都执行这组检查。先检查版本、格式和四个目标，再分别运行调试和发布模式测试。随后构建 JS 命令行，运行默认样例和 Wasm GC 溯源示例，核对缺片 2、两段各 10 帧、缺口 [2000, 3000) ms，以及 3150 ms 命中的 004 号分片 [15, 4193) 字节。此步骤不需要浏览器或媒体解码器。

## 一键验收

需要 MoonBit（`moonc` ≥ `1.0.0-rc3`）、Node.js 24、Python 3.10+、C 编译器、FFmpeg（含 libvpx）、ffprobe 和 libopus 动态库（Ubuntu 上的 libopus0）。如果只想验证五秒样例，可直接跳到[运行样例](#运行样例)。

```sh
python3 tools/verify.py
```

[验收脚本](../tools/verify.py)先检查实际使用的 `moonc` 版本，再用 `moon check --target all --deny-warn` 检查所有声明的目标。Node 命令行、网页和 libopus 对照入口只在 JS 上构建，两个库和溯源示例在四个目标运行。验收将视频导出到临时目录。构建产物位于 `_build/`。完整运行应看到以下结果。

| 环节 | 当前固定输入的结果 |
| --- | --- |
| MoonBit 格式检查、静态检查与测试 | JS 全量 97 项，Native、Wasm 和 Wasm GC 各 94 项纯库与示例测试 |
| Node.js 集成测试 | 19 项 CLI 测试、6 项浏览器解码与音频峰值测试和 3 项断点画面测试 |
| [录制头](../rescue/header_wbtest.mbt) | 逐字节切开头部，两片相邻时输出一致，中间有缺片时不导出。版本矛盾时 CLI 返回 3，视频和 ZIP 都不会创建输出目录 |
| [无清单编号分片](usage.md#只有编号分片时) | 非零首号、缺首片、缺末片、混合命名与范围溢出。原始范围与清单一致时，两份报告和导出字节相同 |
| [ZIP 独立读取](../tools/archive_check.py) | 五秒样例、双缺片的两种策略、音视频和透明度场景，共核对 12 段视频及 5 份报告的完整字节、目录与 CRC。重复打包结果相同 |
| 独立 Opus 包检查 | 3,098 组包布局与系统 libopus 对照 |
| 五秒样例 | 25 个原始时间点中 20 帧来源与摘要一致，缺口内 5 帧均无命中。另测隐藏帧 |
| Chrome 固定录制 | 54 组单视频轨输入、21 组双轨输入、22 组双轨重新分片输入、8 组音频晚到输入、[6 组音轨断点](audio.md#分片编号齐全时的音轨断点) |
| [多缺片组合](multiple-gaps.md) | 279 组，每组测试完整簇与前缀两种策略 |

[GitHub Actions](../.github/workflows/verify.yml) 在每个 PR 和 main 分支的 Ubuntu 任务中运行完整验收（含快速验收），另用 `moon info` 核对公开接口。测试数量会随新增用例变化，任意一步失败都会中断验收。

### 核对发布附件

在同一份源码中完成一键验收后，运行下列命令。输出目录须为新目录。

```sh
python3 tools/package_release.py _build/distribution
(cd _build/distribution && shasum -a 256 -c SHA256SUMS.txt)
```

[打包工具](../tools/package_release.py)按 `moon.mod` 版本号命名附件。它把已测试的 HTML 原样复制，另将 Node 命令行、说明、许可和五秒缺片样例打包。在临时目录解压后分别测试清单与无清单输入、帧定位和 ZIP 导出，独立解码并核对 20 个保留帧的原始时间与载荷。完整对照录制不会进入发布包。

[打包测试](../tools/package_release.py)使用临时目录，先按内容建立帆船清单，再仅放入除 07 号以外的 15 个分片。解压后的命令行版先确认 3352 毫秒没有命中。随后依次提供中间翻转一位的 07 号、03 号、00 号和正确的 07 号。检查只采用第 4 份文件，3352 毫秒精确命中。FFmpeg 和 ffprobe 独立核对补片后所有 110 帧的时间戳、压缩数据及解码图像摘要。临时目录的 07 号仍应缺失。

打包时还会核对[逐片对照演示](demo.md#验证多保留的-12-帧)。先用解压出的 CLI 找到增量最大的 12 号，再只提供剩余 15 片，分别导出两种策略的结果。对每一段单独运行 FFmpeg，按原始时间戳核对编码包与解码图像的 SHA-256。86 帧和 98 帧均须与合成录制对应画面一致，新增的 12 帧从 5.022 秒到 5.789 秒。查询 5022 毫秒时，只有纳入前缀的结果可以命中。

CI 将这三个文件保存在 `WebMRescue-release` 构建产物中，不会自动发布。正式附件可从 [GitHub Releases](https://github.com/Ksuserkqy/moonWebMRescue/releases/latest) 下载。

### 从关键帧到目标画面

在完成构建后运行 `node tools/frame_check.mjs`。脚本只把五秒样例的 000、001、003 和 004 号分片送入 MoonBit。按全部 25 个原始时间点分别取包，缺口内 5 次应没有任何解码输入。另 20 次各自从一个全新的 FFmpeg 进程开始，不能沿用前一次的参考帧。

[独立测试](../tools/frame_check.mjs)将每次的 VP8 包按 [IVF 布局](https://ffmpeg.org/doxygen/trunk/ivfenc_8c_source.html)写入内存管道，只有图像尺寸、时基和本次解码所需的压缩数据与时间戳。对整个序列逐帧核对原始时间和解码平面 SHA-256。完整对照文件只交给外部解码器。这个检查发生在 RGB 转换之前，和下面的 PNG 对照互补。

### 断点画面验证

[断点对照](usage.md#断点对照)使用 MoonBit 的 `frame_window` 和 `frame_packets` 获取来源和视频包。每个画面从本段最近的关键帧开始，按 [WebCodecs](https://www.w3.org/TR/webcodecs/) 输出顺序核对时间、尺寸和帧数。对成对的 VP8 流单独解码透明度，依照 [WebM Alpha 方法一](https://wiki.webmproject.org/alpha-channel)读取附加流的 Y 平面。音频不参与静帧解码。

完成下一节的环境准备后，单独运行 `node --test --test-name-pattern="gap pictures" tools/offline.test.cjs`。对三组合成录制分别移除 07 号，保存两侧的 PNG。独立对照只用 FFmpeg 和 libvpx 读取完整的合成录制，按固定时间戳取图。浏览器不读取对照文件。

| 录制 | 左侧画面 | 右侧画面 |
| --- | ---: | ---: |
| 帆船 | 3281 ms | 4188 ms |
| 双轨 | 1538 ms | 2519 ms |
| 透明 | 1598 ms | 2501 ms |

6 张 PNG 的 Alpha 必须逐像素相同。为容纳颜色转换与透明度舍入，Alpha 至少为 64 的像素按 RGB 各通道计算平均绝对误差，每张图须低于 4（取值 0 到 255）。这是固定合成样例的像素检查，不证明其他录制的颜色逐字节一致。另用 [Node 测试](../tools/picture.test.mjs)注入错时、漏帧、裁剪、解码异常和取消请求。

单次取图每路至多 480 帧，单包至多 16 MiB，合计编码数据至多 32 MiB，单边至多 4096 像素，总像素至多 4096 × 2304，每路解码超时 12 秒。不支持解码、超限或核对失败时保留可确认的结构来源，禁止保存错误的画面。这些限制不影响原有的 WebM 导出。

### 另行检查浏览器

安装新版 Chrome。在一键验收完成后，用以下命令将浏览器测试工具安装到忽略的构建目录，复测两个版本。测试仅使用合成输入。

```sh
npm install --prefix _build/browser --ignore-scripts --no-audit --no-fund --no-save playwright-core@1.62.1
export NODE_PATH="$PWD/_build/browser/node_modules"
node tools/offline.test.cjs
node tools/build-demo.mjs --pages
node tools/pages.test.cjs
node tools/audio_gap.test.cjs
```

[离线测试](../tools/offline.test.cjs)在断网 Chrome 中逐一对照 17 种帆船输入在两种策略下的 34 份报告与导出字节，验证目录导入、时间查询、双缺片和四个样例的逐段解码。无清单目录还覆盖取消、错误范围、嵌套同名分片和损坏清单。另用键盘触发 ZIP 下载并逐段比对 CLI 输出，核对包内的定位和解码明细。打包中切换缺片不得下载旧结果。压缩数据损坏时，即使结构可读也不得标为解码通过。[时钟测试](../tools/decode.test.mjs)另外覆盖两种音频时钟、偏差过大、采样数错误和缺少解码器。

[Pages 测试](../tools/pages.test.cjs)逐字节核对公开版本只内嵌帆船的 16 个分片和[音频晚到](https://ksuserkqy.github.io/moonWebMRescue/#late-audio)的 19 个分片，验证默认缺片、直达首包和解码峰值。下方可选命令会访问公开部署，用全新浏览器会话验证下载的网页与初次响应逐字节相同。断网后继续切换缺片、验证解码、保存并重新导入视频。

[音轨断点测试](../tools/audio_gap.test.cjs)在公开版和离线完整版中检查三种删除操作。下载受损输入后逐字节校验，交给 CLI 独立分析，与网页报告对照，再重新导入并检查断点画面与解码结果。六组 FFmpeg 对照见[音轨断点实验](audio.md#分片编号齐全时的音轨断点)。

```sh
VERIFY_PAGES_LIVE=1 node tools/audio_gap.test.cjs
VERIFY_PAGES_LIVE=1 node tools/pages.test.cjs
```

## 验证发布包

```sh
python3 tools/check_package.py
python3 tools/check_package.py --registry
```

两条命令都在临时目录中创建独立应用，需 MoonBit、Node.js 24、Python 3.10+、Git 和 C 编译器。第一条使用本地 `moon package` 产物。第二条需要联网，执行 `moon add` 安装本次发布的版本。若检出的是尚未发布的新版本，只运行第一条。

- [脚本](../tools/check_package.py)逐个校对本地 ZIP 中的文件名和内容，确认只分发两个库、测试、公开接口、模块清单、使用指南和 MIT 许可。解包后检查所有目标、生成文档并运行库测试。自动比对 `moon doc` 生成的模块首页和 `README.md`，避免发布成功但文档首页为空。
- 独立应用直接使用[安装指南](../MOONCAKES.md)里的 `moon.pkg` 和 `main.mbt`，对照四个目标的实际输出。然后复制五秒样例的四个现存分片和溯源示例源码，在四个目标运行所有到达顺序与编码包溯源测试。不会复制参考文件、完整录制或预期结果。
- CI 在每个 PR 检查本地包，无需发布权限。正式发布后可以用第二条命令验证公共仓库的版本。

## 核心库覆盖率

[Verify 工作流](../.github/workflows/verify.yml)会单独测量两个纯库，在运行摘要中列出各文件的命中点。[覆盖率脚本](../tools/core_coverage.py)为每次测试建立临时目录，只读取本次构建的插桩信息和命中记录。

```sh
python3 tools/core_coverage.py
python3 tools/core_coverage.py --uncovered
```

使用 `moonc v1.0.0-rc3+59b6157b9` 时，v0.8.0 两个库的 92 项测试在 JS 目标命中 1,323 / 1,345 个插桩点，约 98.4%。编译器和目标会改变插桩点。该统计只衡量代码执行情况，独立解码及内容一致性由下方实验验证。

- [混合断点测试](../rescue/mixed_gaps_wbtest.mbt)在四组关键帧之间分别保留音频、丢掉一个音频包或丢掉整片。27 种组合各取 3 个字节切分位置，倒序送入分片，独立回读每段的来源、时间和解码依赖。另测用备份替换摘要不符的分片后，文件内原有的音轨断点仍然存在。
- [容器测试](../rescue/clusters_wbtest.mbt)把能独立通过结构校验的视频簇放入索引或标签中，确认它不会被导出，随后的预测帧也不能沿用旧参考。
- [双轨测试](../rescue/audio_wbtest.mbt)覆盖重复配置、不连续音频、同轨时间回退和可变码率包中的空帧，并要求后续独立片段重新预热。[透明度测试](../rescue/alpha_wbtest.mbt)拒绝同一帧的重复附加平面。
- [资源测试](../rescue/limits_wbtest.mbt)用 257 个槽位引用同一个 1 MiB 字节块，验证普通和带摘要的输入都会在合并前触发 256 MiB 限制。

## 运行样例

安装 [MoonBit 工具链](https://www.moonbitlang.com/download/) 和 Node.js 24，在仓库根目录执行。默认目标为 JavaScript。以下命令仅分析样例和运行测试。

```sh
moon run .
moon test
```

[录制清单](../fixtures/capture.json)预期有 5 个分片，[实际目录](../fixtures/chunks/)故意缺少编号 002。编号 003 和 004 的分界还将一个视频簇的起始标记切成两半。样例共 5 秒，每秒 5 帧。

| 原始时间窗 | 处理方式 | 保留帧数 |
| --- | --- | ---: |
| 0 ≤ t < 2 秒 | 导出第 1 段 | 10 |
| 2 ≤ t < 3 秒 | 跳过不完整的视频簇 | 0 |
| 3 ≤ t < 5 秒 | 跨相邻分片识别有效起点，导出第 2 段 | 10 |

恢复过程只读清单和分片。[完整原片](../fixtures/complete.webm)与两个 reference 文件供对照使用。可查阅[预期结果](../fixtures/expected.json)。

## 真实浏览器录制实验

[四组 Chrome 合成录制](../fixtures/chrome/)保留 MediaRecorder 原始分片边界。帆船场景共 16 个分片、110 帧。普通矩形样例共 17 个分片。第一个分片只有一个字节。完整录制可读取 70 帧，临时拿掉编号 7 后，恢复两段共 46 帧。逐个缺片测试会重新按源时间戳、压缩包摘要与原始字节检查结果。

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

[带同步脉冲的样例](../fixtures/chrome/av/)来自 Chrome 159 的 MediaRecorder。20 个原始分片包含 70 帧 VP8 与 80 个 Opus 包。临时移除 007.bin 时，预期保留两段，各有 23 帧视频和 24 个音频包、34 帧视频和 39 个音频包。第二段从原始视频时间 2,519 ms 起播，首个音频包在 2,572 ms，保留了原有的 53 ms 时间差。

```sh
moon run . -- --manifest fixtures/chrome/av/capture.json
moon build --target js --release
python3 tools/av_check.py
```

要验证另一份完整合成录制，可使用 `python3 tools/av_check.py _build/new-av`。详见[重新录制与验收](audio.md)。

另用 [19 片录制](../examples/late-audio/)核对首个音频包晚到 658 ms 的情况。运行 `python3 tools/startup_check.py`，检查完整输入、跨片拆分、可信备份、损坏与独立重启共 8 个场景，详见[首包晚到](audio.md#首包晚到)。

该模式仅支持[实测布局与同步约束](audio.md)。每段的首个视频帧必须是关键帧。连续簇可以只含音频，也可以从依赖先前画面的帧开始。断点后清空两路历史，重新找起点。双轨只保留完整簇，`--keep-prefix` 不放宽此限制。

## 单文件导出内存

可选实验会在临时目录生成一份 40 秒 720p VP8 测试视频。需要 FFmpeg、ffprobe、Python 3 和 Node.js 24。仅跑当前版本时省略 `--baseline`。对照命令用 Git 取出优化前的源代码并在新临时目录构建，工作区不会切换版本。

```sh
moon build --target js --release
old=$(mktemp -d)
git archive 3d183ff | tar -xf - -C "$old"
(cd "$old" && moon build --target js --release)
python3 tools/export_bench.py --baseline "$old/_build/js/release/build/webmrescue.js"
```

[测量脚本](../tools/export_bench.py)在同一次实验内复用生成的 1,200 帧视频，交替启动两个版本，每版 5 个独立进程。对照完整 JSON 与输出视频的 SHA-256，用 ffprobe 逐包比较原始时间和编码数据，再用 libvpx 解码。只统计 Node 进程的 `process.resourceUsage().maxRSS`，不含生成素材和验证的开销。

在 macOS arm64、Node 24.18.0 和 FFmpeg 9.0.2 上，输入 48,923,250 字节，峰值中位数从 199.5 MiB 降至 102.0 MiB，降低 48.9%。不同平台、编码器、内存分配和分片布局会影响读数，CI 不设内存阈值。改进来自[分两次写出](library.md#分两次写出视频)。输入仍在内存中分析，相邻分片需要合并，浏览器创建 Blob 也有独立开销。

## 分片目录的内存

这次单独比较读入多片录屏的开销。基线 `fbd6961` 已包含上面的单文件导出优化，同时支持无清单目录。两个版本都通过相同的 `--chunks` 和 `--range` 读取编号分片。

```sh
moon build --target js --release
prior=$(mktemp -d)
git archive fbd6961 | tar -xf - -C "$prior"
(cd "$prior" && moon build --target js --release)
python3 tools/export_bench.py --fragmented --baseline "$prior/_build/js/release/build/webmrescue.js"
```

按字节数将同一份合成视频均分成 64 片，先测全部保留，再移除 25 和 41 号。每种情况各版本交替启动 5 次。除了逐包对照和独立解码，还按报告的首尾编号与偏移回读原始字节，验证每段的媒体部分与标注范围完全相同，范围内没有缺片。

在同一台 macOS arm64 机器上，本次 48,924,274 字节输入的 Node 峰值内存中位数如下。缺口位置会改变最长连续区间的大小，测试结果仅适用于本次录制和分片方式。

| 输入 | 独立输出 | 匹配视频包 | 优化前 | 优化后 | 降幅 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 64 片齐全 | 1 段 | 1,200 | 199.1 MiB | 153.0 MiB | 23.2% |
| 缺少 25、41 号 | 3 段 | 1,022 | 168.3 MiB | 150.3 MiB | 10.7% |

JS 目标用纯 MoonBit 的 `Bytes::makei` 生成连续区间。单片直接沿用原始字节，多片合并时省去一份等长的临时缓冲区。空槽立即结束当前区间。合并和帧来源定位共用一份分片边界索引，只有离开当前分片才重新查找。其余编译目标保留批量写入路径。[跨目标测试](../rescue/invariants_wbtest.mbt)逐一核对 65,536 个单字节分片的原始位置，还覆盖非零首号、多个缺口和跨片标记。

## 跨簇预测帧

```sh
moon build --target js --release
python3 tools/continuation_check.py
```

[对照程序](../tools/continuation_check.py)用 FFmpeg 的 testsrc2 和 libvpx 在临时目录生成 6 秒 VP8 录屏，每秒 10 帧，每 20 帧一个关键帧，每簇 5 帧。12 个簇中仅 3 个能独立起播。完整输入应导出一段 60 帧的画面。如果从 500 ms 起的第二个簇丢失，则保留前 5 帧，跳过依赖中断的后续预测帧，从 2000 ms 恢复后 40 帧。

清单的 00 保存头部，01 至 12 各保存一个簇。ffprobe 给出每个视频包的位置，脚本只在相邻包之间寻找标记。分别测完整输入和逐簇移除，共 13 个场景，累计 630 帧。逐段核对来源、原始字节、包时间、载荷 SHA-256 和独立 libvpx 解码后的图像摘要。另用 [MoonBit 测试](../rescue/clusters_wbtest.mbt)覆盖分片接缝、截断、长度溢出、载荷内伪标记和跨缺口依赖。

实际录屏请保留原始编号和空槽。若事先把整簇无痕删除再拼成单文件，仅凭剩余结构无法证明中间是否丢失过依赖。

## 与直接拼接的对照

在 52 个单缺片场景中，WebMRescue 按完整簇保留 3,082 个与原片匹配的视频包，未发现多余或不匹配的包。开启 `--keep-prefix` 后，47 个场景多恢复了共 331 个匹配包，合计 3,413 个，仍无不匹配项。FFmpeg 9.0.2 直接拼接封装保留了 3,477 个匹配包，另有 105 个无法匹配。差额中的 395 个匹配包在完整簇范围外。结果限于这些合成录制，详见[方法与取舍](measurements.md)。

```sh
moon build --target js --release
python3 tools/evaluate.py
```

## 损坏范围回归

[系统化测试](../rescue/invariants_wbtest.mbt)对三个最小有限长度簇的 111 字节媒体区穷举 6,216 个非空连续缺口。测试从原始分片和报告偏移重新取出保留字节，检查未跨缺口、时间单调、再次恢复得到相同输出。另对三类最小输入逐比特翻转，并覆盖不同分片粒度。任意位翻转可能仍构成合法压缩数据，这些测试只约束结构和来源。

这项测试发现首个 Cluster 标记只剩 1–3 字节时，原逻辑会误判整个录制头失效。现在完整校验 Info 和 Tracks 后可丢弃这段残余，在下一段连续数据内独立寻找有效关键帧。

[验收脚本](../tools/verify.py)还在临时副本中清除第 3 秒关键帧的显示位。ffprobe 能读到 10 个包，却只解出 9 幅画面。分别改变 VP8 和容器的可见性标志后，恢复结果都从 4,000 ms 的下一组关键帧重新开始，后 5 帧的时间戳和载荷仍与原片相同。查询 3,000 ms 无结果。
