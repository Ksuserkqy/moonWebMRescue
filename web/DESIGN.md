---
name: WebMRescue
description: 在离线工作台上按原始时间核对录屏片段与缺口。
colors:
  pine: "#086554"
  mint: "#e4f3ed"
  rust: "#ad401a"
  apricot: "#ffede3"
  ink: "#172a2c"
  muted: "#576967"
  line: "#d9e0dd"
  paper: "#ffffff"
  canvas: "#f4f6f3"
  viewer: "#132528"
typography:
  title:
    fontFamily: 'system-ui, "PingFang SC", "Microsoft YaHei", sans-serif'
    fontSize: "1.65rem"
    fontWeight: 685
    lineHeight: 1.36
    letterSpacing: "-.025em"
  section:
    fontFamily: 'system-ui, "PingFang SC", "Microsoft YaHei", sans-serif'
    fontSize: "1.14rem"
    fontWeight: 650
    lineHeight: 1.5
    letterSpacing: "-.018em"
  body:
    fontFamily: 'system-ui, "PingFang SC", "Microsoft YaHei", sans-serif'
    fontSize: "15px"
    fontWeight: 400
    lineHeight: 1.5
  timecode:
    fontFamily: '"SFMono-Regular", Consolas, "Liberation Mono", monospace'
    fontSize: ".85rem"
    fontWeight: 400
    lineHeight: 1.5
rounded:
  tag: "5px"
  button: "7px"
  segment: "10px"
  corner: "14px"
spacing:
  compact: "6px"
  group: "12px"
  inset: "16px"
  panel: "24px"
components:
  button-primary:
    backgroundColor: "{colors.pine}"
    textColor: "{colors.paper}"
    rounded: "{rounded.button}"
    padding: "0 17px"
  button-primary-hover:
    backgroundColor: "#094b41"
  button-quiet:
    textColor: "{colors.pine}"
    rounded: "{rounded.button}"
    padding: "0 13px"
  button-link:
    textColor: "{colors.pine}"
  button-icon:
    rounded: "{rounded.button}"
    size: "36px"
  source-tag:
    textColor: "#3c5750"
    backgroundColor: "#e3eae5"
    padding: "3px 8px"
    rounded: "{rounded.tag}"
  segment:
    rounded: "{rounded.segment}"
    textColor: "{colors.ink}"
  segment-selected:
    backgroundColor: "#eff9f4"
  timeline:
    rounded: "{rounded.tag}"
    backgroundColor: "{colors.canvas}"
    height: "35px"
  slot:
    rounded: "{rounded.button}"
    height: "40px"
    backgroundColor: "#f5f8f6"
    textColor: "#38544d"
  slot-missing:
    backgroundColor: "{colors.rust}"
    textColor: "{colors.paper}"
  transport:
    backgroundColor: "{colors.viewer}"
    textColor: "{colors.paper}"
    padding: "5px 12px"
---

# Design System: WebMRescue

## Overview

**Creative North Star: "原始时间线"**

预览、片段列表和时间线共用原始录制时间。切换片段时，列表选中态与时间线高亮一起移动。

白色工作区围绕深色播放器展开。画面用于预览，帧数、时间戳与来源范围供逐项核对。

**Key Characteristics:**
- 片段编号在列表与时间线上对应。
- 缺口有斜纹，缺片按钮有叉号。
- 时间码和字节偏移使用等宽字体。

## Colors

松绿用于打开录屏和下载等操作，薄荷色用于分片悬停。铁锈橙标出缺片与诊断，杏色衬底用于警告。浅灰绿铺底，细线分区，次要文字用灰绿。

**The Gap Rule.** 片段之间的缺口同时用斜纹和列表文字标出，保留区间才可点击预览。

## Typography

中文沿用系统无衬线字体。文件名超长时单行省略，保留完整标题。正文使用等宽数字，时间码、分片编号和报告数据使用等宽字体。

**The Timecode Rule.** 列表展示首帧和末帧的原始时间戳，精确到毫秒。边界缺失时标明未知。

## Layout

- 宽屏工作区居中（最大 1120px），预览和结果按 1.85∶1 分栏，下方时间线通栏。宽度不超过 960px 时收紧间距。
- 宽度不超过 790px 时依次显示预览、时间线与模拟控件、结果。帆船、双轨和透明示例分别每行排列 8、5、6 个分片。宽度不超过 530px 时减少刻度并压缩播放控件。
- 宽度至少 791px 时，按窗口高度（820px、740px）逐级压缩上下留白和工作区宽度。

## Elevation & Depth

工作区用浅阴影，报告对话框用较深阴影和遮罩。内部片段靠描边与底色表示选中。

## Shapes

工作区和弹窗共用大圆角，片段行、按钮、来源标签依次收小。播放图标置于圆形底上，时间线各区间紧邻。

## Components

- **操作**　主按钮用于打开录屏或下载报告。返回示例用描边按钮，查看报告、下载 ZIP 和恢复全部用文字按钮。结果区的两项操作在窄屏下保留文字，隐藏图标。键盘焦点有橙色外框（3px），减少动态效果时关闭过渡。
- **原始编号**　选取无清单目录时，弹窗列出已有分片与范围。原始首尾编号需要用户确认，自动标出未覆盖现有文件或过大的范围。取消操作在读取媒体前结束。
- **预览**　保持视频比例，播放时隐藏中央图标，键盘聚焦时重新显示。拖动仅限当前片段。
- **示例**　从标题旁的下拉框切换录制。双轨显示扬声器按钮，默认静音。透明度通过方格衬底呈现。每次切换恢复为缺少 7 号分片。
- **片段**　左侧预览或暂停，右侧独立下载。列表中的虚线标明跳过原因与已知时长。
- **解码验证**　结果区底部说明已做的检查。主动验证后，各片段用文字标注通过、失败或未验证，详情列出各轨道的解码数或停止原因。
- **恢复策略**　默认只接受完整簇。结果区内勾选保留完整帧后，旁边显示此次实际多保留的帧数。详情中标明前缀所在行。
- **报告**　时间查询使用原始毫秒数，结果显示实际时间与分片中的字节范围。滚动时保留关闭按钮，表格中的时间码整组显示。
- **模拟缺片**　仅示例显示。默认单选，勾选多选时逐片切换，旁边显示缺失数量。三段以上时压缩列表留白，选中片段保持可见。没有可用片段时禁用播放并保留诊断。

## Do's and Don'ts

- **Do** 同步更新片段选中态、时间线和播放位置。
- **Do** 给纯图标按钮提供可读的操作名称。
- **Don't** 不要把首末帧的时间差标成精确播放时长。
- **Don't** 不要把结构校验或浏览器预览标成逐帧解码验证。
