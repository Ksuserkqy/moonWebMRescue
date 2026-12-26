# 如何比较恢复质量

```sh
moon build --target js --release
python3 tools/evaluate.py
python3 tools/evaluate.py --json > _build/cases.json
```

需要 Node.js 24、Python 3.10+、FFmpeg（含 libvpx）与 ffprobe。测试使用合成录制，不读取用户目录。原始五秒样例保留现有缺口；Chrome 三组控制录制先按原始 Blob 边界分别移除一个分片，再分别做一次无缺片对照。相同的帧会在多个场景出现，因此下表是累计包数。

## 外部对照

对每个场景，将同样一组剩余字节按编号直接拼接，保留原始时间，分别运行以下两种常用处理。WebMRescue 则保留缺片槽位，将清单及实际存在的文件交给 CLI。完整对照文件仅供独立校验。

```sh
ffmpeg -copyts -i joined.webm -map 0:v:0 -c:v copy copy.webm
ffmpeg -copyts -fflags +discardcorrupt -i joined.webm -map 0:v:0 -c:v copy discard.webm
```

macOS arm64、FFmpeg 9.0.2 实测。52 个单缺片输入中有 4 个无法提供完整初始化数据，三种处理均没有得到可用输出。其余 48 个输入的产物均通过 FFmpeg `-xerror` 解码，解码成功并不能保证内容一致。

| 处理方式 | 匹配原片的包 | 无法匹配的包 | 含不匹配包的场景 | 匹配但位于完整簇之外的包 |
| --- | ---: | ---: | ---: | ---: |
| 直接拼接 + FFmpeg 复制 | 3,477 | 105 | 13 | 395 |
| 加上 discardcorrupt | 3,477 | 105 | 13 | 395 |
| WebMRescue 完整簇 | 3,082 | 0 | 0 | 0 |

三组无缺片输入共 250 个包。三种处理均保留全部 250 包，没有不匹配项。

## 计数方法和局限

- ffprobe 取视频包的 `pts_time` 与 `data_hash`（SHA-256）。两项都一致才算匹配。每个原始包最多计一次，重复包不能增加成绩。
- 通过 ffprobe 独立找关键帧和相邻容器边界，根据缺失文件的原始范围推导可完整保留的簇。逐段比较恢复序列，校验簇原始字节、时间戳、帧数和独立起播。透明度单独用 libvpx 解出 alpha 并比较像素摘要。
- “无法匹配”包括时间戳不同、载荷不同或额外重复的包，不能直接换算为肉眼可见的损坏帧数。匹配也不能单独证明参考帧依赖完整。此表不把成功封装、解码和字节一致混为一谈。
- 测试只覆盖仓库的合成录制与指定的两种直接拼接策略。其他 FFmpeg 版本、参数或专门修复流程可能有不同结果。没有原片或可信摘要时，实际恢复只能报告结构证据。
