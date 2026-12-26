# WebMRescue

浏览器录屏分片上传中断后，剩余文件可能从一个视频块的中间开始。WebMRescue 先定位缺失的分片，再从可验证的关键帧位置继续读取，将缺口前后的完整片段分别导出，保留原始时间戳。

当前为 MoonBit 命令行原型，提供一个可复现的 VP8 单视频轨实验。丢失的画面无法补回。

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

## 导出并复核

```sh
moon run . -- --export
python3 tools/compare.py
```

第一条命令在仓库根目录创建 recovered-1.webm 和 recovered-2.webm。导出采用排他创建，遇到同名文件会停止。重新导出前请先将上次的结果移到其他目录。

第二条命令可选，需安装 Python 3、FFmpeg 和 ffprobe。它会对两段结果做解码检查，逐帧对比时间戳和压缩数据摘要，再试一次直接拼接剩余字节的对照实验。

在 FFmpeg 9.0.2 上，本样例恢复的 20 帧均与原片一致。直接拼接后封装得到 21 帧，其中第 2 秒有一帧与原片不符。对照输入存在刻意制造的损坏，可能出现 EBML 解析错误，具体表现取决于 FFmpeg 版本。

## 复用 MoonBit 恢复库

在同一模块的 `moon.pkg` 中导入 `"Ksuserkqy/webmrescue/rescue"`。把每个序号放在一个槽位，缺片用空字节占位。分析不会写文件。

```mbt
let plan = @rescue.recover(chunks, base=0)
let report = plan.report
let first : Bytes? = plan.output(0)
```

[公开接口](rescue/pkg.generated.mbti)同时给出初始化数据、片段、视频簇和丢弃区的来源。字节范围左闭右开，首尾偏移分别相对于对应分片。样例第二段的范围为 `[3:900, 4:12194)`，标记的前两个字节位于 003。时间窗只使用被拒视频簇的可读时间码和下一次有效起点，无法确定的边界留空。`last_ms` 是最后一帧的时间戳，不代表播放结束时间。

## 实现与限制

[io.mbt](io.mbt) 读取样例，[main.mbt](main.mbt) 负责诊断和按需导出。[纯 MoonBit 核心](rescue/) 将连续分片按区间合并，校验 WebM 头、时间单位、单路 VP8 轨道及尺寸。只在确认边界后跳过已知长度的损坏元素，保留同一文件内损坏前后的独立片段。导出重建 Segment 和 Info，去掉失效索引和旧时长，保留原始视频簇。可用 `moon test rescue --target wasm-gc --deny-warn` 独立运行核心回归。

支持毫秒时间码、已知长度 Cluster、单帧 SimpleBlock、单路 VP8 视频。首块须为零偏移关键帧，块时间戳严格递增，轨道号为 1–126。当前为内存模式，最多 65,536 个槽位、共 256 MiB。暂不处理音轨、通用 WebM 布局或索引重建。结构通过仍可能含有损坏的压缩数据，解码与逐帧对照请按上节进行。

实现参考 [RFC 8794](https://www.rfc-editor.org/rfc/rfc8794.html)（EBML）、[RFC 9559](https://www.rfc-editor.org/rfc/rfc9559.html)（Matroska）、[RFC 6386](https://www.rfc-editor.org/rfc/rfc6386.html)（VP8）、[W3C 录制规范](https://www.w3.org/TR/mediastream-recording/)和 [WebM 容器指南](https://www.webmproject.org/docs/container/)。

## 许可证

本项目采用 [MIT 许可证](LICENSE)。
