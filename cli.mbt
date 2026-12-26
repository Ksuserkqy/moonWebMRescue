///|
priv enum Input {
  Single(String)
  Manifest(String)
}

///|
priv struct Options {
  trace_ms : Int32?
  checksums : Bool
  zip : Bool
  keep_prefix : Bool
  input : Input
  output : String?
}

///|
fn options(args : ArrayView[String]) -> Result[Options, String] {
  let mut input = None
  let mut trace_ms = None
  let mut output = None
  let mut export_files = false
  let mut i = 0
  while i < args.length() {
    match args[i] {
      "--export" => export_files = true
      "--trace-ms" => {
        guard trace_ms is None && i + 1 < args.length() else {
          return Err("invalid_trace_ms")
        }
        let raw = args[i + 1]
        guard !raw.is_empty() &&
          raw.length() <= 10 &&
          raw.iter().all(c => c is ('0'..<='9')) else {
          return Err("invalid_trace_ms")
        }
        let ms = @string.parse_int(raw, radix=10) catch {
          _ => return Err("invalid_trace_ms")
        }
        trace_ms = Some(ms)
        i += 1
      }
      "--json" | "--keep-prefix" | "--print-checksummed-manifest" | "--zip" =>
        ()
      "--manifest" | "--input" | "--out-dir" => {
        guard i + 1 < args.length() &&
          !args[i + 1].is_empty() &&
          !args[i + 1].has_prefix("-") else {
          return Err("missing_argument")
        }
        let path = args[i + 1]
        if args[i] == "--out-dir" {
          guard output is None else { return Err("multiple_outputs") }
          output = Some(path)
        } else {
          guard input is None else { return Err("multiple_inputs") }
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
  let zip = args.contains("--zip")
  guard export_files || (output is None && !zip) else {
    return Err("export_required")
  }
  let checksums = args.contains("--print-checksummed-manifest")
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
    checksums,
    zip,
    keep_prefix: args.contains("--keep-prefix"),
    input: input.unwrap_or(Manifest("fixtures/capture.json")),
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
    #|moon run . -- --manifest capture.json --print-checksummed-manifest
    #|
    #|默认只分析 fixtures/capture.json，不写文件。
    #|--manifest  使用清单所在目录下的编号分片，空文件视为缺片。
    #|--input     将一个 WebM 文件作为单个连续区间。
    #|--keep-prefix  仅单视频轨，可保留流式视频簇断点前的完整块。
    #|--print-checksummed-manifest  为可信、完整的原始分片生成带 SHA-256 的清单，仅打印。
    #|--trace-ms  按非负整数毫秒定位原始视频帧的分片与字节范围，缺口返回空。
    #|--json      只输出 JSON 报告（不含本地路径或视频内容）。
    #|--export    导出 recovered-1.webm 等文件，遇到重名停止。
    #|--zip       配合 --export，只写 webmrescue.zip，包含各段视频和 JSON 报告。
    #|--out-dir   指定导出目录，默认是当前工作目录。
    #|--help      显示帮助。
    #|
    #|退出码 0 成功，2 参数或输入错误，3 无有效片段，4 导出失败。
  println(usage)
}
