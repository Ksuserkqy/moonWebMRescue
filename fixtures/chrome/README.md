# Chrome MediaRecorder 回归素材

由本项目的 [Canvas 录制脚本](../../tools/record.cjs) 在 Chrome 159.0.8154.113 上生成。画面仅含本地绘制的移动矩形和帧号，无声音、桌面截图或个人录屏。录制使用 VP8、320 × 180、15 fps 请求值和 220 ms 的 `timeslice`。每次 `dataavailable` 返回的 Blob 原样保存为一个分片。计时器、调度与编码器可能改变具体边界。仓库保留一组固定输入以便复现。

| 目录 | 输入 | 完整录制 | 临时移除 007.bin |
| --- | --- | --- | --- |
| opaque | 17 个分片，首片仅 1 字节 | 6 个簇，70 帧 | 保留 24 + 22 帧，跳过 [1668, 3338) ms |

```sh
moon build --target js --release
python3 tools/browser_check.py --all-gaps
```

对照程序只在临时目录生成完整对照文件，用 ffprobe 定位关键帧及其前面的簇边界。它按原始分片长度独立预测能保留的完整簇，逐个模拟缺片，复核源偏移、整个簇的字节、逐帧 PTS、压缩包 SHA-256 和 FFmpeg 解码。缺少录制头或没有可信起点时必须没有输出。此对照仅适用于这里的 Chrome 样本布局，每簇一个关键帧。

要生成第二组独立录制，可在装有 Playwright 和 Chrome 的环境执行以下命令。脚本只接受不存在的目标目录，整个运行无需访问屏幕或输入设备。

```sh
node tools/record.cjs _build/new-capture
python3 tools/browser_check.py _build/new-capture --all-gaps
```
