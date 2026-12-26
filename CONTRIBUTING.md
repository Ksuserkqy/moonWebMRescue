# 参与 WebMRescue

[项目首页](README.md) · [运行示例](docs/demo.md) · [支持范围](docs/library.md) · [复现实验](docs/validation.md)

## 报告恢复差异

请在[现有问题](https://github.com/Ksuserkqy/moonWebMRescue/issues?q=is%3Aissue)中搜索相同现象。公开讨论请使用合成素材。私人录屏、完整本地路径、登录凭据和可识别个人的信息请留在本机。仓库根目录的 `private/` 已被 Git 忽略。

一个便于复现的报告可以写成下面这样。

> 在新版 Chrome 打开[帆船样例](https://ksuserkqy.github.io/moonWebMRescue/#missing=3,9)，缺少 03 和 09 号，未勾选前缀策略。按仓库示例应得到 12、24、38 帧。记录实际各段帧数、首个有差异的原始毫秒数和解码状态。

请说明所用提交、系统、浏览器或工具版本。自定义问题尽量用[合成录制脚本](fixtures/chrome/)复现。若有参考数据，请区分结构检查、解码结果和逐包对照，注明比较的是时间戳、编码数据、像素还是音频样本。

## 本地开发

安装 MoonBit（`moonc` ≥ `1.0.0-rc1`）和 Node.js 24，进入仓库根目录。

```sh
moon fmt
moon check --deny-warn
moon test --deny-warn
moon run .
git status --short
```

默认结果应缺少编号 2，跳过 2000 到 3000 毫秒，得到两段各 10 帧。需要修改公共接口时运行 `moon info`，检查对应的 `.mbti` 差异。完整验证与浏览器测试见[验收说明](docs/validation.md)。

## 提交改动

1. 每个 PR 解决一个具体问题，描述原始现象、选择的做法、兼容范围和复现命令。已有相关 Issue 时请关联。
2. 优先添加能重现原问题的最小测试。改解析器时覆盖截断、长度越界、载荷内同名标记和中断后起播。新音轨或编码还要核对随机访问和同步。
3. 保留五秒样例的 002 缺口和 003、004 之间断开的标记。恢复只读取实际分片与清单。完整对照、参考文件与预期结果只供测试使用。
4. 修改切段、定位或导出时运行 `python3 tools/verify.py`，核对原始时间、来源范围与压缩数据。不要只比较帧数。新增公开素材请注明生成方式和许可。
5. 同步更新 README、相应指南与[更新记录](CHANGELOG.md)。检查差异中没有私人文件、导出结果或构建目录。

项目采用 [MIT 许可](LICENSE)。引用其他项目的代码或资料时，请保留来源及相应许可声明。
