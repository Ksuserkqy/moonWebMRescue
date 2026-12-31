# 更新记录

[项目首页](README.md) · [全部提交](https://github.com/Ksuserkqy/moonWebMRescue/commits/main/) · [验收方法](docs/validation.md)

## [v0.8.0](https://github.com/Ksuserkqy/moonWebMRescue/releases/tag/v0.8.0) · 2026-12-31

[动手移除一个音频包](https://ksuserkqy.github.io/moonWebMRescue/#audio-gap) · [断点画面](docs/audio-gap.png) · [独立复核方法](docs/audio.md#分片编号齐全时的音轨断点)

- [#57](https://github.com/Ksuserkqy/moonWebMRescue/pull/57) 在分片编号连续的录制里识别音轨中断。当前簇满足独立起播和音频预热条件时，保留从关键帧开始的画面。合成录制移除一个纯音频簇后，从 58 帧提高到 70 帧，分成可独立播放的两段。
- 报告新增可选的 `gaps[].discontinuity`，保留相邻 Opus 包的时间戳。视频重启时间单独记录，不能据此推算丢失时长。新增六组实验，核对编码载荷、时间、解码画面和预热后的采样。
- 新增 [81 组混合断点检查](rescue/mixed_gaps_wbtest.mbt)，在四个编译目标上区分音频包丢失、编号缺片与备份替换。
- 网页和离线版可切换三种受损输入，逐帧检查断点，下载同一份受损文件再用命令行复核。公开页面仍只内嵌两份合成录制。

## [v0.7.1](https://github.com/Ksuserkqy/moonWebMRescue/releases/tag/v0.7.1) · 2026-12-29

- [直接核对晚到的音频](https://ksuserkqy.github.io/moonWebMRescue/#late-audio)。公开演示默认仍是缺 07 号的帆船，标题旁可以切换到双轨样例。点击「保存离线版」可将这两份合成样例一起保存。
- 浏览器测试逐一核对 35 个公开分片的内容和 SHA-256，断网后检查 658 毫秒定位、音频峰值、70 帧和 70 个音频包。恢复库与 v0.7.0 相同，更新安装说明和演示链接。

## [v0.7.0](https://github.com/Ksuserkqy/moonWebMRescue/releases/tag/v0.7.0) · 2026-12-29

[查看音轨截图](docs/late-audio.png) · [与 v0.6.0 的差异](https://github.com/Ksuserkqy/moonWebMRescue/compare/v0.6.0...v0.7.0)

- [#54](https://github.com/Ksuserkqy/moonWebMRescue/pull/54) 保留录制开始时连续且可验证的画面，允许首个音频包最晚到 1 秒。Chrome 晚到样例从 58 帧恢复到 70 帧。缺片和损坏后的重启条件保持不变。
- MoonBit 和命令行报告新增 `Segment.onset`，可查首个 Opus 包的来源、两轨起点差和此前的帧数。完整离线版添加「晚到示例」，可跳到首包和预热结束处，验证后查看本地解码峰值。
- [独立对照](docs/audio.md#首包晚到)核对 140 个原始包、70 帧画面和 201,600 个音频采样。补充跨分片首包与 Chrome 连续采样时钟的微秒取整测试。

## [v0.6.0](https://github.com/Ksuserkqy/moonWebMRescue/releases/tag/v0.6.0) · 2026-12-29

[试用备份补片](https://ksuserkqy.github.io/moonWebMRescue/) · [与 v0.5.0 的差异](https://github.com/Ksuserkqy/moonWebMRescue/compare/v0.5.0...v0.6.0)

- 网页能从改名备份找回丢失或摘要不符的整片。补片后可定位原缺口中的画面、核对来源、撤回或导出。默认示例从 98 帧恢复至 110 帧。[操作与截图](docs/demo.md)
- [#52](https://github.com/Ksuserkqy/moonWebMRescue/pull/52) 新增 MoonBit 的 `Manifest::match_backups`、`recover_with_backups` 和 CLI 的 `--backup`。只选取与事先保管的可信清单一致的备份。报告保留备份序号与未找回的编号。
- [#51](https://github.com/Ksuserkqy/moonWebMRescue/pull/51) 修正尾部索引截断时丢失完整流式视频簇、把元数据中的伪标记误认成正片的问题。
- [打包验证](docs/validation.md#核对发布附件)加入独立逐帧对照。用解压后的命令行版从 4 份候选中选出正确的一份，核对 110 帧的时间戳、压缩数据和解码图像。

## [v0.5.0](https://github.com/Ksuserkqy/moonWebMRescue/releases/tag/v0.5.0) · 2026-12-29

[断点对照演示](https://ksuserkqy.github.io/moonWebMRescue/) · [与 v0.4.0 的差异](https://github.com/Ksuserkqy/moonWebMRescue/compare/v0.4.0...v0.5.0)

- [#49](https://github.com/Ksuserkqy/moonWebMRescue/pull/49) 点时间线缺口查看两侧真实保留帧。各侧可独立逐帧检查和下载 PNG，网页支持 VP8 透明度，测试用 FFmpeg 对照画面。
- [#48](https://github.com/Ksuserkqy/moonWebMRescue/pull/48) 新增相邻画面查询 `frame_window`、按精确帧时间取解码包的 `frame_packets` 及命令行 `--around-ms`。缺口中没有精确命中，两侧仍能查看各自的时间与来源。
- [独立取帧复核](docs/validation.md#从关键帧到目标画面)用 20 次独立解码对照原始时间和画面摘要。四个目标均执行示例中的取包检查。

## [v0.4.0](https://github.com/Ksuserkqy/moonWebMRescue/releases/tag/v0.4.0) · 2026-12-28

[体验逐片对照](https://ksuserkqy.github.io/moonWebMRescue/) · [与 v0.3.1 的差异](https://github.com/Ksuserkqy/moonWebMRescue/compare/v0.3.1...v0.4.0)

- [#46](https://github.com/Ksuserkqy/moonWebMRescue/pull/46) 网页提供逐片对照图，可从合成示例直接跳到多保留的第一帧。分片目录支持只读对照并可下载与 CLI 一致的结果。
- [#45](https://github.com/Ksuserkqy/moonWebMRescue/pull/45) 新增 MoonBit 逐片丢失评估和 CLI `--loss-profile`。保留原有缺片，独立比较再丢一片时两种策略的结果。
- [发布验证](docs/validation.md#核对发布附件)独立核对缺 12 号时两种策略保留的每一帧，包括原始时间、编码载荷与解码图像。

## [v0.3.1](https://github.com/Ksuserkqy/moonWebMRescue/releases/tag/v0.3.1) · 2026-12-27

录制头校验、命令行诊断与跨平台复现。[验收清单](docs/validation.md#验收清单) · [与 v0.3.0 的差异](https://github.com/Ksuserkqy/moonWebMRescue/compare/v0.3.0...v0.3.1)

- [#41](https://github.com/Ksuserkqy/moonWebMRescue/pull/41) 验收要求 `moonc` 至少为 `1.0.0-rc3`。新增跨平台[快速验收](docs/validation.md#快速验收)，覆盖四个目标的调试和发布模式，自动核对五秒样例的恢复结果和帧来源。
- [#42](https://github.com/Ksuserkqy/moonWebMRescue/pull/42) 修正 WebM 录制头的版本检查。识别重复或互相矛盾的声明，拒绝使用此类头部导出，并兼容规范定义的空字段默认值。
- [#43](https://github.com/Ksuserkqy/moonWebMRescue/pull/43) 命令行显示跳过的原始字节范围和中文原因。查询已知缺口时说明时间窗，缺少可信录制头时给出处理建议。保留原有 JSON 字段和退出码。
- GitHub 和 Mooncakes 共用项目首页。分发前核对生成的文档和安装版本，独立应用继续测试[两帧最小程序](MOONCAKES.md)。

## [v0.3.0](https://github.com/Ksuserkqy/moonWebMRescue/releases/tag/v0.3.0) · 2026-12-27

在 MoonBit 应用中直接接收乱序分片，按原始范围恢复并追溯画面。[安装示例](MOONCAKES.md) · [与 v0.2.0 的差异](https://github.com/Ksuserkqy/moonWebMRescue/compare/v0.2.0...v0.3.0)

- [#37](https://github.com/Ksuserkqy/moonWebMRescue/pull/37) 新增 `recover_numbered`，显式传入原始首尾编号。重复或越界编号会报错，空文件和未到分片保留缺口。五秒样例的 65 种到达情况按两种策略对照。
- [#38](https://github.com/Ksuserkqy/moonWebMRescue/pull/38) 独立清单和嵌套 JSON 的 `Manifest` 解码共享字段校验。直接解码此前可能接受的不合法路径、范围或摘要，现在会失败。
- [#39](https://github.com/Ksuserkqy/moonWebMRescue/pull/39) 验收检查 `moonc` 下限并按包声明验证四个编译目标，增加媒体边界测试，在 CI 摘要中显示纯库覆盖率。
- [Mooncakes 分发](https://mooncakes.io/docs/Ksuserkqy/webmrescue) 只包含可移植库及配套文件。CI 解包、生成文档、运行库测试，再从独立应用复现两帧和五秒样例。命令行和离线网页仍通过 GitHub Releases 下载。

## [v0.2.0](https://github.com/Ksuserkqy/moonWebMRescue/releases/tag/v0.2.0) · 2026-12-27

已有编号分片就能开始恢复。可将独立视频和来源报告一起保存为 ZIP。[查看与 v0.1.0 的差异](https://github.com/Ksuserkqy/moonWebMRescue/compare/v0.1.0...v0.2.0)

### 只有编号分片的目录

- [#34](https://github.com/Ksuserkqy/moonWebMRescue/pull/34) 网页可先检查目录中的文件名，再确认录制时的首尾编号。支持取消、缺首片诊断和明确的范围提示。
- [#33](https://github.com/Ksuserkqy/moonWebMRescue/pull/33) 新增 `inspect_filenames` 和 `--chunks DIR --range 首号:末号`。确认原始范围后复用清单恢复逻辑，保留缺失槽位。已有清单、重复编号或混合命名会中止识别。

### 批量保存

- [#32](https://github.com/Ksuserkqy/moonWebMRescue/pull/32) 网页增加「下载 ZIP」。包内报告附带已完成的解码检查和帧定位，支持断网与键盘操作。
- [#31](https://github.com/Ksuserkqy/moonWebMRescue/pull/31) `--export --zip` 将各段视频和报告写入同一份 ZIP。使用纯 MoonBit 写出目录和 CRC-32，独立验证归档内容、冲突保护和写入失败回滚。

### 读取与导出开销

- [#35](https://github.com/Ksuserkqy/moonWebMRescue/pull/35) JS 目标在合并连续分片时省去一份临时缓冲区。新增[分片目录内存对照](docs/validation.md#分片目录的内存)，覆盖完整输入和双缺口输入。
- [#30](https://github.com/Ksuserkqy/moonWebMRescue/pull/30) 新增 `Recovery::output_parts`。命令行分两次写出，浏览器用同样的两个字节范围生成 Blob。提供[导出测量脚本](docs/validation.md#单文件导出内存)和输出一致性验证。

### 连续的单轨 VP8 录制

- [#29](https://github.com/Ksuserkqy/moonWebMRescue/pull/29) 保留相邻视频簇之间的预测帧依赖。缺片或损坏后重新寻找关键帧。增加 [13 组跨簇对照](docs/validation.md#跨簇预测帧)，每段独立解码并对照原始时间、载荷与画面。

## [v0.1.0](https://github.com/Ksuserkqy/moonWebMRescue/releases/tag/v0.1.0) · 2026-12-26

### 画面来源与独立验证

- [#26](https://github.com/Ksuserkqy/moonWebMRescue/pull/26) 检查 VP8 的显示位和容器的不可见标志。隐藏参考帧不再计入可见画面或时间定位。
- [#25](https://github.com/Ksuserkqy/moonWebMRescue/pull/25) 支持对新录制的双轨合成素材进行逐片缺失实验。CI 增加分片位置改变的对照。
- [#24](https://github.com/Ksuserkqy/moonWebMRescue/pull/24) 实现 [#23](https://github.com/Ksuserkqy/moonWebMRescue/issues/23) 的多处缺片模拟、可分享场景与 65,536 种组合验证。
- [#21](https://github.com/Ksuserkqy/moonWebMRescue/pull/21)、[#20](https://github.com/Ksuserkqy/moonWebMRescue/pull/20) 库、网页和 CLI 可用原始毫秒数反查分片编号与帧载荷位置。
- [#19](https://github.com/Ksuserkqy/moonWebMRescue/pull/19)、[#18](https://github.com/Ksuserkqy/moonWebMRescue/pull/18) 引入只读包迭代器与浏览器逐段解码。单列视频、透明度和 Opus 的解码证据。

### 浏览器与命令行

- [#22](https://github.com/Ksuserkqy/moonWebMRescue/pull/22) 验收通过后自动发布仅含合成帆船样例的单文件网页，可保存到本地。
- [#17](https://github.com/Ksuserkqy/moonWebMRescue/pull/17) 完整离线版可切换帆船、双轨和透明度录制。
- [#14](https://github.com/Ksuserkqy/moonWebMRescue/pull/14)、[#13](https://github.com/Ksuserkqy/moonWebMRescue/pull/13) 支持目录导入和传输前保存的 SHA-256 清单，单独隔离不匹配分片。
- [#11](https://github.com/Ksuserkqy/moonWebMRescue/pull/11)、[#8](https://github.com/Ksuserkqy/moonWebMRescue/pull/8)、[#7](https://github.com/Ksuserkqy/moonWebMRescue/pull/7) 加入合成帆船录制、断网预览、缺片切换与两种保留策略的比较。
- [#2](https://github.com/Ksuserkqy/moonWebMRescue/pull/2) 支持自定义分片清单、单个 WebM、JSON 报告和拒绝覆盖的批量导出。

### MoonBit 库与复现实验

- [#16](https://github.com/Ksuserkqy/moonWebMRescue/pull/16)、[#15](https://github.com/Ksuserkqy/moonWebMRescue/pull/15) 增加独立 Opus 检查库及受限 Chrome VP8 + Opus 双轨恢复，核对原始时间、图像和预热后的音频样本。
- [#12](https://github.com/Ksuserkqy/moonWebMRescue/pull/12) 限制重叠扫描、报告规模、输出数量和重复头部大小。
- [#10](https://github.com/Ksuserkqy/moonWebMRescue/pull/10)、[#9](https://github.com/Ksuserkqy/moonWebMRescue/pull/9) 加入可选的流式簇完整前缀和两组 FFmpeg 直接封装对照。
- [#6](https://github.com/Ksuserkqy/moonWebMRescue/pull/6)、[#5](https://github.com/Ksuserkqy/moonWebMRescue/pull/5) 接入四目标 CI，穷举最小样例的连续缺口，修复首个簇标记只剩部分字节时的误判。
- [#4](https://github.com/Ksuserkqy/moonWebMRescue/pull/4)、[#3](https://github.com/Ksuserkqy/moonWebMRescue/pull/3)、[#1](https://github.com/Ksuserkqy/moonWebMRescue/pull/1) 将初始化、视频簇和来源校验提取为纯 MoonBit 库，支持 MediaRecorder 流式簇与配对透明度块。

### 初始版本

[原型与五秒样例](https://github.com/Ksuserkqy/moonWebMRescue/commit/c2356f1) · [MIT 许可](https://github.com/Ksuserkqy/moonWebMRescue/commit/cc0a945)
