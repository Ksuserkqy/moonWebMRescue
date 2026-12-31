# MoonBit 库与输入边界

[返回项目首页](../README.md) · [在线演示](https://ksuserkqy.github.io/moonWebMRescue/)

## 添加依赖

在使用者的项目根目录执行 `moon add Ksuserkqy/webmrescue@0.7.1`，然后将所需包加入调用方的 `moon.pkg`。以下两个包可以分别使用。

| 导入路径 | 适用场景 |
| --- | --- |
| `Ksuserkqy/webmrescue/rescue` | 从完整或部分录制字节切出视频段，查询逐帧来源，按需导出 |
| `Ksuserkqy/webmrescue/opus` | 独立检查 OpusHead 和 Opus 包结构，读取采样数、声道标志和填充 |

[Mooncakes](https://mooncakes.io/docs/Ksuserkqy/webmrescue) 分发纯库和测试。[最小程序](../MOONCAKES.md)可直接在新建应用中运行。下文的仓库示例命令请在 WebMRescue 源码根目录执行。

## 复用 MoonBit 恢复库

导入 `rescue` 后，把每个序号放在一个槽位，缺片用空字节占位。分析不会写文件。

```mbt
let plan = @rescue.recover(chunks, base=0, keep_prefix=false)
let report = plan.report
let first : Bytes? = plan.output(0)
```

原始 JSON 文本用 `@rescue.parse_manifest(text)`，它还会限制长度、拒绝重复键。清单嵌在更大的 JSON 文档中时，用 `@json.parse(text, reject_duplicate_keys=true)` 解析外层，再调用 `@json.from_json`。两条路径都会检查目录和文件名、编号范围、媒体类型及摘要。通用 JSON 解码收到的是已解析的值，外层原始大小和重复键由调用者检查。

已解析的清单可调用 `manifest.recover(chunks, observed=Some(digests))`。由宿主为每个存在的槽位计算 SHA-256，缺片位置传空字符串。没有预期摘要则省略 `observed`。该接口会拒绝长度不一致或摘要缺失的观测值。

[公开接口](../rescue/pkg.generated.mbti)同时给出初始化数据、片段、视频簇和丢弃区的来源。字节范围左闭右开，首尾偏移分别相对于对应分片。样例第二段的范围为 `[3:900, 4:12194)`，标记的前两个字节位于 003。时间窗只使用被拒视频簇的可读时间码和下一次有效起点，无法确定的边界留空。`last_ms` 是最后一帧的时间戳，不代表播放结束时间。

### 分片乱序到达

只拿到部分分片时，可以按到达顺序传入编号与字节对。先从录制记录取得**包含首尾的原始范围**。不要用收到的最小号和最大号推断范围，这会隐藏首尾丢失。

```mbt
let result = @rescue.recover_numbered(
  [(4, part4), (1, part1), (0, part0), (3, part3)],
  first=0,
  last=4,
)
```

[可运行示例](../examples/trace/main.mbt)中，2 号缺失，3 和 4 号之间的簇标记仍能识别。未收到和零字节的分片都会留出空槽。返回值为 `Ok(plan)` 时，先检查 `plan.report.error`。首片缺失时报告 `missing_header`，没有可导出视频。可传 `keep_prefix=true` 保留符合条件的流式簇前缀。

编号非负，末号最大为 2,147,483,646，最多 65,536 个槽位。范围无效、编号越界或同一编号重复分别返回 `Err("invalid_range")`、`Err("chunk_out_of_range")`、`Err("duplicate_chunk")`。空文件与重复传输也遵守这个规则。已有可信摘要时，按原始编号放好槽位，用上面的 `manifest.recover` 比较摘要。

### 从文件名识别编号

`@rescue.inspect_filenames(names)` 只接受根目录的文件名列表。成功时返回 `NumberedFiles`，给出模式、现存编号两端和匹配文件数，未打开任何媒体。库会逐一用生成的模式反查文件名，拒绝别名、重号、混合系列和已有清单的目录。

用录制记录确认完整范围后调用 `series.manifest(first, last)`。生成的清单使用当前目录、通用 WebM 类型和包含两端的原始范围，没有 SHA-256。按清单逐个读取槽位，缺片保持为空，照常调用 `manifest.recover`。具体限制见[编号分片](usage.md#只有编号分片时)。

### 从备份找回缺片

在传输前保存[可信清单](cli.md#从改名的备份找回分片)。宿主计算输入的 SHA-256，原分片按编号放置，备份按选择顺序放置。空文件和缺片的字节与摘要均留空。不要将清单预期值当作实际测得的摘要。

```mbt
let selection = manifest.match_backups(observed, candidates)
let result = manifest.recover_with_backups(chunks, observed, copies, candidates)
```

第一步可选，仅读取摘要，成功时返回 `Ok(BackupPlan)`。第二步返回 `Ok((recovery, plan))`，再检查 `recovery.report.error`。每个编号先保留已通过核对的原件，其次按顺序选择首个摘要匹配的备份。同一内容可填回多个编号。若所有备份均不匹配，原本缺失和摘要不符的分片仍分开报告。库接受至多 65,536 个备份，原件和备份合计、补回后的分片各受 256 MiB 限制。

```sh
moon test rescue/backup_wbtest.mbt --target all
moon build --target js --release
node --test --test-name-pattern=backup tools/cli.test.mjs
```

第一项在三个槽分别正常、缺失或损坏时遍历全部备份子集，共 216 种搭配。后一项使用真实摘要。临时副本丢失 00、07 号翻转一位，乱序备份含重复和无关文件。测试对比补片前完整输入和补片后导出的视频字节，并验证单独保存的清单可在原目录丢失后找回全部 16 片。所有输入来自合成分片，测试不读对照视频。

### 估算再丢一片的影响

`@rescue.loss_profile(chunks, base=41)` 接收有序分片数组，保留空槽。成功时 `profile.trials` 依次提供原始编号 `trial.chunk` 及 `trial.whole.frames`、`trial.prefix.frames`。真实输入附带摘要时请使用 `manifest.loss_profile(chunks, observed=Some(digests))`，摘要格式与 `manifest.recover` 一致。逐次复用空槽数组，返回计数和诊断，不持有媒体载荷。详见[使用限制](usage.md#逐片评估丢失影响)。

### 分两次写出视频

`plan.output_parts(0)` 返回 `OutputParts?`。按顺序写入 `header` 和 `media` 两个只读 `BytesView`，结果与 `plan.output(0)` 完全一致。前者是重建的初始化头，后者借用通过校验的连续区间。负数或越界索引返回 `None`。修改报告数组不会改变这两个视图。

若通过 FFI 处理视图，只能读取 `[view.start_offset(), view.start_offset() + view.length())`。底层 `view.data()` 可能还含被跳过的内容或其他片段，不能整块发送、改写或转移所有权。CLI 分两次写入同一独占文件。浏览器在 Worker 中用这两个范围构建 Blob。保留视图会延长底层录屏的内存寿命。需要单块独立字节时继续用 `output`。

### 将输出写入同一份 ZIP

`plan.zip_parts(report_json)` 返回有序的只读视图数组。按各自范围顺序写入同一文件，即可获得包含所有片段与报告的 ZIP。它只分配目录与记录头，复用重建头、媒体和报告的字节。进入接口的 `report_json` 是宿主提供的非空 UTF-8 JSON，按原样保存，调用方负责内容和隐私。没有可导出片段、报告为空或超过 32 MiB 时返回 `None`。

[实现](../rescue/archive.mbt)遵循 [PKWARE APPNOTE](https://pkware.cachefly.net/webdocs/casestudies/APPNOTE.TXT) 的 4.3.7、4.3.12 和 4.3.16 节，固定文件名与时间，使用 Store 和 CRC-32。每个片段的校验覆盖重建头和媒体两个范围。CRC 只用于容器校验。录屏的完整性仍依赖录制时的可信摘要。

### 在代码中定位一帧的原始字节

[可运行示例](../examples/trace/)仅依赖纯 MoonBit 库。构建时嵌入四份实际存在的公开分片，运行时没有文件读写。

```sh
moon run examples/trace
moon run examples/trace --target wasm-gc
```

`plan.frame_at(t_ms)` 在一段的首末视频帧时间内，返回原始时间不晚于查询值的最近一帧。片段索引从 0 开始。缺口、首帧之前和末帧之后都返回 `None`。例如 2,200 ms 位于缺口，3,150 ms 命中第二段的 3,000 ms 帧。该帧的 VP8 载荷是 004 分片的 `[15, 4193)`，共 4,178 字节。透明度另有 `alpha` 范围。位置索引按含视频帧的簇保存，定位时只在命中处附近读取包。

### 从断点两侧取帧

`plan.frame_window(ms)` 给出三个可选的 `FrameTrace`，分别是严格早于指定时刻的 `before`、恰好同一时间的 `exact`、严格晚于指定时刻的 `after`。判断两帧可否连续播放时要检查 `segment_index` 是否一致。要逐帧移动，请从返回的真实时间戳继续查询，避免按假定帧率累加毫秒。

`plan.frame_packets(pts_ms)` 只接受精确的视频时间戳。命中时返回从本段最近的 VP8 关键帧到目标帧的独立迭代器，含两端，跳过 Opus。色彩包紧接其可选的 Alpha 包，两路分别送入各自的 VP8 解码器，核对输出时间和尺寸。不要把预测帧单独交给新解码器。缺口和两帧之间的时刻都返回 `None`。

```mbt
let window = plan.frame_window(2200)
if window.before is Some(left) && plan.frame_packets(left.pts_ms) is Some(packets) {
  for packet in packets {
    println(packet.pts_ms)
  }
}
```

稀疏索引对每个含视频的簇保留最后一帧时间、簇起点和可回溯的起播簇位置。定位时在候选区间内找最后一个关键帧，不会从前一段借用解码状态。包内容借用原始数据。接口只做结构判断，调用方需要自行解码。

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

### 识别音轨断点

`Gap.discontinuity` 是可选的 `Discontinuity`。若音频时间向前跳跃、两侧都有独立合格的片段，它记录相邻音频包的 `before_ms` 与 `after_ms`，原因为 `audio_discontinuity`。此时 `Gap.start_ms` 为空，`resume_ms` 是新段首幅视频画面的时间。空的 `discarded` 和 `missing` 是有效结果。调用方应把这个边界与编号缺失、摘要不符和废弃原始字节分开显示。[六组实验](audio.md#分片编号齐全时的音轨断点)

### 追溯双轨起点

对双轨片段，`plan.report.segments[i].onset` 为 `Some(TrackStart)`。其中 `offset_ms` 等于首个 Opus 包时间减视频首帧时间，负数表示音频先到。`leading_frames` 只计算时间严格早于首包的视频帧，同毫秒的画面不计入。`first_packet` 是首个 Opus 压缩包的 `Source`，可跨分片，不含容器的块头。它与 `plan.packets(i)` 遍历到的第一个 Opus 包对应。单轨片段的 `onset` 为 `None`。参见[录制与字节对照](audio.md#首包晚到)。

## 复用 Opus 包检查器

[opus 包](../opus/pkg.generated.mbti)是独立的纯 MoonBit 组件。在 `moon.pkg` 导入 `"Ksuserkqy/webmrescue/opus"`。调用 `@opus.inspect_head(data[:])` 读取版本 1、映射族 0 的单声道或双声道 OpusHead。调用 `@opus.inspect_packet(data[:])` 检查普通的非自定界 Opus 包，取得帧数、每声道 48 kHz 采样数、填充长度及空帧数。两者在不满足支持范围时返回 `None`。该检查器不解码音频。

```sh
moon test opus --deny-warn
moon build --target js --release
python3 tools/opus_check.py
```

测试遍历 256 个 TOC 值，覆盖四种分帧方式、变长帧、连续填充及 120 毫秒上限。[独立对照](../tools/opus_check.py)将 3,098 组固定种子输入交给系统 libopus 和 MoonBit，比较有效性、帧数、时长、立体声标记、空帧和填充。规范依据为 [RFC 6716 §3](https://www.rfc-editor.org/rfc/rfc6716.html#section-3) 与 [RFC 7845 §5.1](https://www.rfc-editor.org/rfc/rfc7845.html#section-5.1)。

## 实现与限制

[io.mbt](../io.mbt) 读取清单或单文件，[diagnostics.mbt](../diagnostics.mbt) 解释缺口和来源，[main.mbt](../main.mbt) 负责 JSON 报告和按需导出。[纯 MoonBit 核心](../rescue/) 将连续分片按区间合并，校验 WebM 头、时间单位、视频尺寸与可选的 Opus 轨道。只在确认边界后跳过已知长度的损坏元素，保留同一文件内损坏前后的独立片段。导出重建 Segment 和 Info，去掉失效索引和旧时长，保留原始视频簇。可用 `moon test rescue --target wasm-gc --deny-warn` 独立运行核心回归。

[录制头](../rescue/header.mbt)按 [RFC 8794 §11.2](https://www.rfc-editor.org/rfc/rfc8794.html#section-11.2) 校验七个单值字段。文档类型必须是 `webm`，EBML 读取版本为 1，最大 ID 和长度字段分别为 4、8 字节。WebM 的最低读取版本须为 1 到 4，且不能高于文档版本。允许写入方使用较高的版本号及任意字段顺序。上述数值字段省略或为空时采用[规范默认值](https://www.rfc-editor.org/rfc/rfc8794.html#section-6.1)。重复声明或版本矛盾返回 `invalid_ebml`，即使缺口后有关键帧也不导出。

支持毫秒时间码、已知或未知长度 Cluster、单帧 SimpleBlock 或[配对透明度 BlockGroup](validation.md#真实浏览器录制实验)、一路 VP8 视频及可选的受限 Opus 音轨。未知长度簇按子元素边界前进，遇到下一个簇、受支持的同级元数据或恰好位于完整块后的文件末尾才收束。默认在缺片处没有结束证据时整簇丢弃。报告的 `boundary` 区分 `size`、`next_cluster`、`metadata` 和 `eof`。文件末尾无法证明原录制是否还有更多内容。每段必须从关键帧起播。单视频轨每簇首块的时间偏移须为零，同一轨的块时间戳严格递增，轨道号为 1–126。当前为内存模式，最多 65,536 个槽位、共 256 MiB。音频限[实测的 Chrome Opus 布局](audio.md)，不处理其他音轨、通用 WebM 布局或索引重建。结构通过仍可能含有损坏的压缩数据，解码与逐帧对照见[验收说明](validation.md)。

同一片段内相邻的 VP8 SimpleBlock 簇可以从预测帧延续解码，报告中该簇的 `starts_with_keyframe` 为 false。缺片、拒绝的簇、未识别的字节或分隔两段的元数据会清除依赖。透明度布局仍要求每簇同时从两路关键帧开始。参见[跨簇实验](validation.md#跨簇预测帧)和 [VP8 解码依赖](https://www.rfc-editor.org/rfc/rfc6386.html#section-3)。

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

这些是当前内存实现的工程限制。遇到限制不表示录屏一定损坏。可用[边界回归](../rescue/limits_wbtest.mbt)核对重叠候选、密集伪标记和大头部等情况。
