///|
priv enum Input {
  Single(String)
  Manifest(String)
  Numbered(String, Int32, Int32)
}

///|
priv struct Options {
  trace_ms : Int32?
  around_ms : Int32?
  profile : Bool
  checksums : Bool
  zip : Bool
  keep_prefix : Bool
  input : Input
  backups : Array[String]
  output : String?
}

///|
fn decimal(raw : StringView) -> Int32? {
  guard !raw.is_empty() &&
    raw.length() <= 10 &&
    raw.iter().all(c => c is ('0'..<='9')) else {
    return None
  }
  let value = @string.parse_int(raw, radix=10) catch { _ => return None }
  Some(value)
}

///|
fn options(args : ArrayView[String]) -> Result[Options, String] {
  let mut input = None
  let backups = []
  let mut directory = None
  let mut bounds = None
  let mut trace_ms = None
  let mut around_ms = None
  let mut output = None
  let mut export_files = false
  let mut i = 0
  while i < args.length() {
    match args[i] {
      "--export" => export_files = true
      "--trace-ms" => {
        guard trace_ms is None &&
          i + 1 < args.length() &&
          decimal(args[i + 1][:]) is Some(ms) else {
          return Err("invalid_trace_ms")
        }
        trace_ms = Some(ms)
        i += 1
      }
      "--around-ms" => {
        guard around_ms is None &&
          i + 1 < args.length() &&
          decimal(args[i + 1][:]) is Some(ms) else {
          return Err("invalid_around_ms")
        }
        around_ms = Some(ms)
        i += 1
      }
      "--range" => {
        guard bounds is None &&
          i + 1 < args.length() &&
          args[i + 1].split_once(":") is Some((a, b)) &&
          decimal(a) is Some(first) &&
          decimal(b) is Some(last) &&
          first <= last &&
          last < 0x7fffffff &&
          last - first < 65536 else {
          return Err("invalid_range")
        }
        bounds = Some((first, last))
        i += 1
      }
      "--loss-profile"
      | "--json"
      | "--keep-prefix"
      | "--print-checksummed-manifest"
      | "--zip" => ()
      "--manifest" | "--input" | "--chunks" | "--out-dir" | "--backup" => {
        guard i + 1 < args.length() &&
          !args[i + 1].is_empty() &&
          !args[i + 1].has_prefix("-") else {
          return Err("missing_argument")
        }
        let path = args[i + 1]
        if args[i] == "--backup" {
          guard backups.length() < 65536 else { return Err("backup_limit") }
          backups.push(path)
        } else if args[i] == "--out-dir" {
          guard output is None else { return Err("multiple_outputs") }
          output = Some(path)
        } else if args[i] == "--chunks" {
          guard input is None && directory is None else {
            return Err("multiple_inputs")
          }
          directory = Some(path)
        } else {
          guard input is None && directory is None else {
            return Err("multiple_inputs")
          }
          input = Some(
            if args[i] == "--input" {
              Single(path)
            } else {
              Manifest(path)
            },
          )
        }
        i += 1
      }
      _ => return Err("unknown_option")
    }
    i += 1
  }
  match (directory, bounds) {
    (None, None) => ()
    (Some(dir), Some((first, last))) => input = Some(Numbered(dir, first, last))
    (Some(_), None) => return Err("range_required")
    (None, Some(_)) => return Err("unexpected_range")
  }
  let zip = args.contains("--zip")
  guard export_files || (output is None && !zip) else {
    return Err("export_required")
  }
  let checksums = args.contains("--print-checksummed-manifest")
  let profile = args.contains("--loss-profile")
  if !backups.is_empty() &&
    (!(input is Some(Manifest(_))) || checksums || profile) {
    return Err("backup_options")
  }
  if around_ms is Some(_) &&
    (export_files || checksums || profile || trace_ms is Some(_)) {
    return Err("around_options")
  }
  if profile &&
    (
      export_files ||
      checksums ||
      trace_ms is Some(_) ||
      args.contains("--keep-prefix")
    ) {
    return Err("profile_options")
  }
  if checksums &&
    (
      !(input is Some(Manifest(_))) ||
      export_files ||
      trace_ms is Some(_) ||
      args.contains("--json") ||
      args.contains("--keep-prefix")
    ) {
    return Err("checksum_options")
  }
  Ok({
    trace_ms,
    around_ms,
    profile,
    checksums,
    zip,
    keep_prefix: args.contains("--keep-prefix"),
    input: input.unwrap_or(Manifest("fixtures/capture.json")),
    backups,
    output: if export_files {
      Some(output.unwrap_or("."))
    } else {
      None
    },
  })
}

///|
fn help() -> Unit {
  let usage =
    #|WebMRescue · VP8 录屏恢复，支持部分 Chrome VP8 + Opus 录制
    #|
    #|moon run . -- [--manifest capture.json | --input clip.webm] [--json] [--keep-prefix]
    #|              [--trace-ms N] [--export [--zip] [--out-dir DIR]]
    #|
    #|moon run . -- --around-ms 2200 [--keep-prefix] [--json]
    #|moon run . -- --loss-profile [--json]
    #|moon run . -- --chunks fixtures/chunks --range 0:4 --json
    #|moon run . -- --manifest capture.json --print-checksummed-manifest
    #|moon run . -- --manifest checked.json --backup a.part --backup b.part --json
    #|
    #|默认只分析 fixtures/capture.json，不写文件。
    #|--manifest  使用清单所在目录下的编号分片，空文件视为缺片。
    #|--backup    配合带 SHA-256 的 --manifest，按内容补齐缺失或损坏的分片。每个备份文件重复指定一次。
    #|--input     将一个 WebM 文件作为单个连续区间。
    #|--chunks    读取没有 capture.json 的目录，至少两个同系列 .bin 或 .part 文件。
    #|--range     配合 --chunks，原始首号:末号，含两端和所有缺片，例如 0:4。
    #|--loss-profile  逐一模拟再缺一片，比较两种策略。仅分析，不导出。
    #|--keep-prefix  仅单视频轨，可保留流式视频簇断点前的完整块。
    #|--print-checksummed-manifest  为可信、完整的原始分片生成带 SHA-256 的清单，仅打印。
    #|--around-ms   只读查询严格早于、等于、晚于原始毫秒的相邻画面，可跨缺口列出来源。
    #|--trace-ms  按原始毫秒定位帧来源。命中已知缺口时提示时间窗，JSON 中帧为空。
    #|--json      只输出 JSON 报告（不含本地路径或视频内容）。
    #|--export    导出 recovered-1.webm 等文件，遇到重名停止。
    #|--zip       配合 --export，只写 webmrescue.zip，包含各段视频和 JSON 报告。
    #|--out-dir   指定导出目录，默认是当前工作目录。
    #|--help      显示帮助。
    #|
    #|退出码 0 成功，2 参数或输入错误，3 无有效片段，4 导出失败。
  println(usage)
}
