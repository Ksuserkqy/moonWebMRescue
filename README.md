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

## 实现与限制

[io.mbt](io.mbt) 按序号分组并保留缺口。[clusters.mbt](clusters.mbt) 解析有限长度的 EBML 元素，检查时间码、SimpleBlock 边界、关键帧标记及 VP8 帧头。[main.mbt](main.mbt) 输出统计并按需导出。[测试](clusters_wbtest.mbt) 覆盖缺片、跨文件标记和伪起始标记。

当前仅支持样例使用的毫秒时间码、已知长度 Cluster、单帧 SimpleBlock 和单路 VP8 视频。暂不处理音轨、通用 WebM 布局或索引重建。下一步将验证真实浏览器录制、尾部截断和关键帧依赖。可参考 [W3C 录制规范](https://www.w3.org/TR/mediastream-recording/)及 [WebM 容器指南](https://www.webmproject.org/docs/container/)。

## 许可证

本项目采用 [MIT 许可证](LICENSE)。
