# Chrome MediaRecorder 回归素材

由本项目的 [Canvas 录制脚本](../../tools/record.cjs) 在 Chrome 159.0.8154.113 上生成。画面仅含本地绘制的[帆船动画](../../tools/voyage.cjs)或移动矩形和帧号，不采集麦克风、摄像头、桌面或个人录屏。双轨样例的音频由 Web Audio 在内存中生成，每秒一个 10 毫秒同步脉冲，其余样例无声。录制使用 VP8、15 fps 请求值。帆船场景使用 960 × 540、480 ms 的 `timeslice`，另三组使用 320 × 180、220 ms 的 `timeslice`。每次 `dataavailable` 返回的 Blob 原样保存为一个分片。计时器、调度与编码器可能改变具体边界。仓库保留一组固定输入以便复现。

| 目录 | 输入 | 完整录制 | 临时移除 007.bin |
| --- | --- | --- | --- |
| voyage | 16 个分片，原创帆船动画 | 10 个簇，110 帧 | 保留 48 + 50 帧，跳过 [3352, 4188) ms |
| opaque | 17 个分片，首片仅 1 字节 | 6 个簇，70 帧 | 保留 24 + 22 帧，跳过 [1668, 3338) ms |
| av | 20 个分片，帧号与同步脉冲 | 25 个簇，70 帧视频、80 包音频 | 保留 23 + 34 帧视频、24 + 39 包音频 |
| alpha | 18 个分片，动态透明度 | 6 个簇，70 帧 | 保留 24 + 34 帧，跳过 [1668, 2501) ms |

```sh
moon build --target js --release
python3 tools/browser_check.py fixtures/chrome/voyage --all-gaps
python3 tools/browser_check.py --all-gaps
python3 tools/browser_check.py fixtures/chrome/alpha --all-gaps
python3 tools/av_check.py
```

对照程序只在临时目录生成完整对照文件，用 ffprobe 定位关键帧及其前面的簇边界。它按原始分片长度独立预测能保留的完整簇，逐个模拟缺片，复核源偏移、整个簇的字节、逐帧 PTS、压缩包 SHA-256 和 FFmpeg 解码。缺少录制头或没有可信起点时必须没有输出。前三条 browser_check.py 对照仅适用于每簇一个视频关键帧的单视频轨样本。双轨使用独立的 [av_check.py](../../tools/av_check.py)，可处理跨簇视频依赖及只含音频的簇。

透明测试还需要 FFmpeg 的 libvpx 解码器。脚本从原始视频包识别 BlockAdditional，独立解出 alpha 平面，对每个输出帧的透明度像素计算 SHA-256 并逐帧核对。原始 alpha 样本的画面随时间变化，可以避免全不透明图像掩盖透明度丢失。

要生成第二组独立录制，可在装有 playwright-core 1.62.1 和 Chrome 的环境执行以下命令。脚本只接受不存在的目标目录，每次均创建断网浏览器上下文，无需访问屏幕或输入设备。

```sh
node tools/record.cjs _build/new-av --av
moon run . -- --manifest _build/new-av/capture.json
python3 tools/av_check.py _build/new-av
node tools/record.cjs _build/new-voyage --voyage
python3 tools/browser_check.py _build/new-voyage --all-gaps
node tools/record.cjs _build/new-capture
python3 tools/browser_check.py _build/new-capture --all-gaps
node tools/record.cjs _build/new-alpha --alpha
python3 tools/browser_check.py _build/new-alpha --all-gaps
```
