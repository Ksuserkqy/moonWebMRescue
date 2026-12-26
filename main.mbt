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
    println(
      "跳过时间窗 [\{describe(gap.start_ms)}, \{describe(gap.resume_ms)})",
    )
    for d in gap.discarded {
      println("  跳过 \{d.source.bytes} 字节（\{d.reason}）")
    }
  }
  if report.error is Some(reason) {
    println("无法导出（\{reason}）")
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
    let s = segment.source
    println(
      "片段 \{i+1} 保留 \{segment.frames} 帧，来源 [\{s.first_chunk}:\{s.first_offset}, \{s.last_chunk}:\{s.end_offset})",
    )
  }
  println("已通过结构校验，尚未验证解码。")
}

///|
/// Set the status without truncating a report buffered on stdout.
extern "js" fn set_status(code : Int32) -> Unit =
  #| (code) => { process.exitCode = code; }

///|
fn show_source(label : String, s : @rescue.Source) -> Unit {
  println(
    "  \{label} 原始载荷 [\{s.first_chunk}:\{s.first_offset}, \{s.last_chunk}:\{s.end_offset})，\{s.bytes} 字节",
  )
}

///|
fn show_trace(ms : Int32, frame : @rescue.FrameTrace?) -> Unit {
  guard frame is Some(found) else {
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
fn report_document(
  code : String?,
  report : @rescue.Report?,
  exported : Int32,
  trace : (Int32, @rescue.FrameTrace?)?,
) -> Json {
  let validation = if report is Some(value) && value.integrity is Some(_) {
    "structure_and_checksums"
  } else {
    "structure_only"
  }
  let result : Json = {
    "schema_version": 1,
    "validation": @json.to_json(validation),
    "error": code.map(Json::string).unwrap_or(@json.null),
    "report": report.map(@json.to_json).unwrap_or(@json.null),
    "exported": @json.to_json(exported),
  }
  if trace is Some((ms, frame)) && result is Object(fields) {
    fields["trace"] = {
      "requested_ms": @json.to_json(ms),
      "frame": frame.map(@json.to_json).unwrap_or(@json.null),
    }
  }
  result
}

///|
fn respond(
  json : Bool,
  status : Int32,
  code : String?,
  report~ : @rescue.Report? = None,
  exported~ : Int32 = 0,
  zip~ : Bool = false,
  trace~ : (Int32, @rescue.FrameTrace?)? = None,
) -> Unit {
  if json {
    println(report_document(code, report, exported, trace).stringify())
  } else {
    if report is Some(value) {
      explain(value)
    }
    if trace is Some((ms, frame)) {
      show_trace(ms, frame)
    }
    if status == 2 && code is Some(reason) {
      let advice = match reason {
        "range_required" =>
          "请用 --range 指定录制时的首号和末号，例如 0:4。"
        "unexpected_range" => "--range 仅与 --chunks 同用。"
        "invalid_range" =>
          "请检查原始编号。须包含全部分片，最多 65,536 个槽位。"
        "ambiguous_series" =>
          "分片命名不一致或编号重复，请改用 --manifest 和清单。"
        "manifest_present" =>
          "目录已有 capture.json，请用 --manifest 指定它。"
        "missing_manifest" =>
          "目录需要至少两个同系列的 .bin 或 .part 文件，其他布局请用 --manifest。"
        _ => "请使用 --help 查看用法。"
      }
      println("输入错误（\{reason}），\{advice}")
    } else if status == 4 && code is Some(reason) {
      println(
        "导出失败（\{reason}），请检查目标目录与同名文件。",
      )
    } else if zip && exported > 0 {
      println(
        "已将 \{exported} 个片段和 JSON 报告写入 webmrescue.zip。",
      )
    } else if exported > 0 {
      println("已导出 \{exported} 个片段。")
    }
  }
  set_status(status)
}

///|
fn main {
  let args = @env.args()[2:]
  if args.contains("--help") || args.contains("-h") {
    help()
    return
  }
  let json = args.contains("--json")
  let opts = match options(args) {
    Ok(opts) => opts
    Err(code) => return respond(json, 2, Some(code))
  }
  let capture = match read_capture(opts.input) {
    Ok(capture) => capture
    Err(code) => return respond(json, 2, Some(code))
  }
  if opts.checksums {
    return match capture.checksummed() {
      Ok(text) => println(text)
      Err(code) => respond(false, 2, Some(code))
    }
  }
  let plan = match capture.analyze(opts.keep_prefix) {
    Ok(value) => value
    Err(code) => return respond(json, 2, Some(code))
  }
  let report = Some(plan.report)
  let trace = opts.trace_ms.map(ms => (ms, plan.frame_at(ms)))
  if plan.report.error is Some(reason) {
    return respond(json, 3, Some(reason), report~, trace~)
  }
  if opts.output is Some(dir) {
    let exported = plan.report.segments.length()
    let code = if opts.zip {
      let text = report_document(None, report, exported, trace).stringify() +
        "\n"
      guard plan.zip_parts(@utf8.encode(text[:])) is Some(parts) else {
        return respond(json, 4, Some("archive_limit"), report~, trace~)
      }
      write_outputs(dir, 1, true, fn(_, emit) {
        for view in parts {
          emit(view.data(), view.start_offset(), view.length())
        }
      })
    } else {
      write_outputs(dir, exported, false, fn(i, emit) {
        let parts = plan.output_parts(i).unwrap()
        for view in [parts.header, parts.media] {
          emit(view.data(), view.start_offset(), view.length())
        }
      })
    }
    if code != "" {
      return respond(json, 4, Some(code), report~, trace~)
    }
    return respond(json, 0, None, report~, exported~, trace~, zip=opts.zip)
  }
  respond(json, 0, None, report~, trace~)
}
