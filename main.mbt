///|
/// Set the status without truncating a report buffered on stdout.
extern "js" fn set_status(code : Int32) -> Unit =
  #| (code) => { process.exitCode = code; }

///|
fn report_document(
  code : String?,
  report : @rescue.Report?,
  exported : Int32,
  trace : (Int32, @rescue.FrameTrace?)?,
  backup : @rescue.BackupPlan?,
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
  if backup is Some(plan) && result is Object(fields) {
    fields["backup"] = @json.to_json(plan)
  }
  result
}

///|
fn explain_backup(backup : @rescue.BackupPlan?) -> Unit {
  guard backup is Some(plan) else { return }
  println(
    "核对 \{plan.candidates} 个备份，采用 \{plan.used} 个，补回 \{plan.fills.length()} 片，仍缺或摘要不符 \{plan.unresolved.length()} 片。",
  )
  for fill in plan.fills {
    let reason = if fill.replaced {
      "原件摘要不符"
    } else {
      "原件缺失"
    }
    println(
      "分片 \{fill.chunk}（\{reason}）采用第 \{fill.candidate_index + 1} 个备份，SHA-256 与清单一致。",
    )
  }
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
  backup~ : @rescue.BackupPlan? = None,
) -> Unit {
  if json {
    println(report_document(code, report, exported, trace, backup).stringify())
  } else {
    explain_backup(backup)
    if report is Some(value) {
      explain(value)
      if value.error is None && trace is Some((ms, frame)) {
        show_trace(ms, frame, value.gaps)
      }
    }
    if status == 2 && code is Some(reason) {
      let advice = match reason {
        "backup_options" =>
          "--backup 需要显式指定 --manifest，不能与 --loss-profile 或 --print-checksummed-manifest 同用。"
        "sha256_required" =>
          "请提供传输前保存的可信 SHA-256 清单。"
        "backup_limit" =>
          "清单槽位与备份文件合计不得超过 65,536 个。"
        "input_too_large" =>
          "原分片与备份合计不得超过 256 MiB，补片后也须符合该限制。"
        "around_options" =>
          "--around-ms 只能搭配输入参数、--keep-prefix 和 --json。"
        "invalid_around_ms" =>
          "请用 --around-ms 指定一个原始时间，范围为 0 至 2147483647 毫秒。"
        "profile_options" =>
          "--loss-profile 仅可搭配输入参数和 --json。"
        "profile_needs_chunks" =>
          "逐片模拟需要至少两个现存分片。"
        "profile_limit" =>
          "逐片模拟最多 64 个槽位，两种策略累计输入上限 512 MiB。"
        "profile_checksum_mismatch" =>
          "分片摘要不符，请先核对清单和来源。"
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
  let capture = match read_capture(opts.input, backups=opts.backups) {
    Ok(capture) => capture
    Err(code) => return respond(json, 2, Some(code))
  }
  if opts.profile {
    return match capture.profile() {
      Err(code) => respond(json, 2, Some(code))
      Ok(profile) =>
        if json {
          let document : Json = {
            "schema_version": 1,
            "loss_profile": @json.to_json(profile),
          }
          println(document.stringify())
        } else {
          explain_profile(profile)
        }
    }
  }
  if opts.checksums {
    return match capture.checksummed() {
      Ok(text) => println(text)
      Err(code) => respond(false, 2, Some(code))
    }
  }
  let (plan, backup) = match capture.analyze(opts.keep_prefix) {
    Ok(value) => value
    Err(code) => return respond(json, 2, Some(code))
  }
  let report = Some(plan.report)
  let trace = opts.trace_ms.map(ms => (ms, plan.frame_at(ms)))
  if plan.report.error is Some(reason) {
    return respond(json, 3, Some(reason), report~, trace~, backup~)
  }
  if opts.around_ms is Some(ms) {
    let window = plan.frame_window(ms)
    if json {
      let document = report_document(None, report, 0, None, backup)
      if document is Object(fields) {
        fields["requested_ms"] = @json.to_json(ms)
        fields["frame_window"] = @json.to_json(window)
      }
      println(document.stringify())
    } else {
      explain_backup(backup)
      explain_window(ms, window)
    }
    return
  }
  if opts.output is Some(dir) {
    let exported = plan.report.segments.length()
    let code = if opts.zip {
      let text = report_document(None, report, exported, trace, backup).stringify() +
        "\n"
      guard plan.zip_parts(@utf8.encode(text[:])) is Some(parts) else {
        return respond(json, 4, Some("archive_limit"), report~, trace~, backup~)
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
      return respond(json, 4, Some(code), report~, trace~, backup~)
    }
    return respond(
      json,
      0,
      None,
      report~,
      exported~,
      trace~,
      backup~,
      zip=opts.zip,
    )
  }
  respond(json, 0, None, report~, trace~, backup~)
}
