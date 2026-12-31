///|
/// Both ends use local chunk offsets. Keep the same half-open convention for
/// retained media, rejected input, and individual VP8 or alpha payloads.
fn byte_range(s : @rescue.Source) -> String {
  "[\{s.first_chunk}:\{s.first_offset}, \{s.last_chunk}:\{s.end_offset})"
}

///|
fn discard_reason(code : String) -> String {
  match code {
    "truncated_cluster" | "truncated_live_cluster" => "视频簇被截断"
    "truncated_metadata" => "索引或元数据被截断"
    "invalid_metadata_size" => "无法确认索引或元数据的长度"
    "incomplete_tail" => "末尾字节不完整"
    "unconfirmed_end" => "无法确认视频簇的结束位置"
    "unframed_bytes" => "未识别为完整元素"
    "invalid_timestamp" | "invalid_timecode" => "无法确认时间顺序"
    "invalid_opus" => "Opus 包不符合支持的格式"
    "audio_discontinuity" | "av_skew" =>
      "音频间隔或音画偏差超出范围"
    "insufficient_av_warmup" => "双轨片段缺少足够的音频预热包"
    "no_keyframe" => "缺少可独立起播的关键帧"
    "unsupported_invisible" => "包含不显示的参考帧"
    "invalid_alpha_block" => "透明度数据与画面不匹配"
    _ => "未通过结构校验"
  }
}

///|
fn recovery_advice(code : String) -> String {
  match code {
    "missing_header" =>
      "请找回同一次录制的首片，并核对原始编号范围。"
    "header_mismatch" =>
      "首片摘要与清单不符。请从可信来源重新取得首片。"
    "invalid_ebml" =>
      "请确认首片包含完整的 WebM 录制头，并核对版本字段。"
    "invalid_info" =>
      "请检查录制信息和时间单位，当前仅支持毫秒。"
    "unsupported_tracks" | "duplicate_tracks" =>
      "请检查轨道声明。当前支持单路 VP8 视频及可选的受限 Opus 音轨。"
    "no_keyframe" =>
      "没有可独立起播的片段。请尝试找回缺片或核对原始录制。"
    "header_limit" | "scan_limit" | "report_limit" | "output_limit" =>
      "已达到处理上限。请确认分片来自同一次录制，并核对原始顺序。"
    _ => "请核对录制头和分片顺序，保留原件以便复查。"
  }
}

///|
fn describe(ms : Int32?) -> String {
  match ms {
    Some(value) => "\{value} ms"
    None => "未知"
  }
}

///|
fn explain(report : @rescue.Report) -> Unit {
  for i in report.missing {
    println("分片 \{i} 缺失")
  }
  if report.integrity is Some(check) {
    println("已按清单核对 \{check.checked} 个分片的 SHA-256。")
    for i in check.mismatched {
      println("分片 \{i} 摘要不符，已隔离")
    }
  }
  for gap in report.gaps {
    if gap.discontinuity is Some(d) {
      println(
        "音频包时间不连续（\{d.reason}），\{d.before_ms} ms 至 \{d.after_ms} ms 相隔 \{d.after_ms-d.before_ms} ms。画面从 \{describe(gap.resume_ms)} 的关键帧重新起播。",
      )
    } else {
      println(
        "跳过时间窗 [\{describe(gap.start_ms)}, \{describe(gap.resume_ms)})",
      )
    }
    for d in gap.discarded {
      println(
        "  \{discard_reason(d.reason)}（\{d.reason}），跳过 \{byte_range(d.source)}，共 \{d.source.bytes} 字节",
      )
    }
  }
  if report.error is Some(reason) {
    println("无法导出（\{reason}）。\{recovery_advice(reason)}")
    return
  }
  if report.audio is Some(track) {
    println(
      "音轨 \{track.track} 为 Opus，\{track.sample_rate} Hz，\{track.channels} 声道。",
    )
    if report.keep_prefix {
      println("双轨录制仅保留完整簇。")
    }
  }
  for i, segment in report.segments {
    for group in segment.clusters {
      if report.audio is Some(_) {
        println(
          "  簇从 \{group.start_ms} 毫秒开始，视频 \{group.frames} 帧，音频 \{group.audio_packets} 包",
        )
        continue
      }
      let label = if group.boundary == "prefix" {
        "截断簇的完整前缀"
      } else {
        "完整视频簇"
      }
      println(
        "  \{label}从 \{group.start_ms} 毫秒开始，有 \{group.frames} 帧",
      )
    }
    if segment.audio is Some(audio) {
      println(
        "  音频 \{audio.packets} 包，从 \{audio.start_ms} ms 到 \{audio.last_ms} ms，预热至 \{audio.warmup_until_ms} ms",
      )
    }
    if segment.onset is Some(onset) {
      println(
        "  音频起点减视频起点 \{onset.offset_ms} ms，首包之前有 \{onset.leading_frames} 帧画面",
      )
      show_source("首个 Opus 包", onset.first_packet)
    }
    let s = segment.source
    println(
      "片段 \{i+1} 保留 \{segment.frames} 帧，来源 \{byte_range(s)}",
    )
  }
  println("已通过结构校验，尚未验证解码。")
}

///|
fn show_source(label : String, s : @rescue.Source) -> Unit {
  println("  \{label} 原始载荷 \{byte_range(s)}，\{s.bytes} 字节")
}

///|
fn show_trace(
  ms : Int32,
  frame : @rescue.FrameTrace?,
  gaps : Array[@rescue.Gap],
) -> Unit {
  guard frame is Some(found) else {
    // The last observed timestamp gives no evidence of the frame duration.
    // Only attribute a miss to a gap when both bounds are known.
    for gap in gaps {
      if gap.start_ms is Some(start) &&
        gap.resume_ms is Some(next_start) &&
        ms >= start &&
        ms < next_start {
        println(
          "\{ms} ms 位于跳过的时间窗 [\{start} ms, \{next_start} ms)，没有保留帧。",
        )
        return
      }
    }
    println("\{ms} ms 不在保留的首末帧范围内。")
    return
  }
  let kind = if found.key { "关键帧" } else { "预测帧" }
  println(
    "\{ms} ms 对应片段 \{found.segment_index+1} 的 \{found.pts_ms} ms \{kind}。",
  )
  show_source("VP8", found.source)
  if found.alpha is Some(plane) {
    show_source("Alpha", plane)
  }
}

///|
fn explain_profile(profile : @rescue.LossProfile) -> Unit {
  fn outcome(r : @rescue.LossResult) -> String {
    if r.error is Some(code) {
      return "0 帧（\{code}）"
    }
    "\{r.frames} 帧 / \{r.segments} 段"
  }
  println(
    "每次额外移除一个现存分片。仅检查结构，未验证解码。",
  )
  for i in profile.missing {
    println("原本缺少分片 \{i}")
  }
  println(
    "当前输入  完整簇 \{outcome(profile.whole)}  保留前缀 \{outcome(profile.prefix)}",
  )
  for t in profile.trials {
    println(
      "再缺 \{t.chunk}  完整簇 \{outcome(t.whole)}  保留前缀 \{outcome(t.prefix)}",
    )
  }
}

///|
fn explain_window(ms : Int32, window : @rescue.FrameWindow) -> Unit {
  fn line(label : String, frame : @rescue.FrameTrace?) -> Unit {
    guard frame is Some(f) else {
      println("\{label}  无对应保留帧")
      return
    }
    let kind = if f.key { "关键帧" } else { "预测帧" }
    println(
      "\{label}  片段 \{f.segment_index + 1} · \{f.pts_ms} ms · \{kind}",
    )
    show_source("VP8", f.source)
    if f.alpha is Some(plane) {
      show_source("Alpha", plane)
    }
  }
  println("原始时间 \{ms} ms 附近的保留画面（仅检查结构）")
  line("之前", window.before)
  line("精确命中", window.exact)
  line("之后", window.after)
  if window.before is Some(a) &&
    window.after is Some(b) &&
    a.segment_index != b.segment_index {
    println(
      "前后帧属于不同片段。时间戳之差不能当作缺口时长。",
    )
  }
}
