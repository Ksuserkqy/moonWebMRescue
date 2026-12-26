///|
priv enum Input {
  Single(String)
  Manifest(String)
}

///|
priv struct Options {
  checksums : Bool
  keep_prefix : Bool
  input : Input
  output : String?
}

///|
fn options(args : ArrayView[String]) -> Result[Options, String] {
  let mut input = None
  let mut output = None
  let mut export_files = false
  let mut i = 0
  while i < args.length() {
    match args[i] {
      "--export" => export_files = true
      "--json" | "--keep-prefix" | "--print-checksummed-manifest" => ()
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
  guard export_files || output is None else { return Err("export_required") }
  let checksums = args.contains("--print-checksummed-manifest")
  if checksums &&
    (
      !(input is Some(Manifest(_))) ||
      export_files ||
      args.contains("--json") ||
      args.contains("--keep-prefix")
    ) {
    return Err("checksum_options")
  }
  Ok({
    checksums,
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
    #|              [--export [--out-dir DIR]]
    #|
    #|moon run . -- --manifest capture.json --print-checksummed-manifest
    #|
    #|默认只分析 fixtures/capture.json，不写文件。
    #|--manifest  使用清单所在目录下的编号分片，空文件视为缺片。
    #|--input     将一个 WebM 文件作为单个连续区间。
    #|--keep-prefix  仅单视频轨，可保留流式视频簇断点前的完整块。
    #|--print-checksummed-manifest  为可信、完整的原始分片生成带 SHA-256 的清单，仅打印。
    #|--json      只输出 JSON 报告（不含本地路径或视频内容）。
    #|--export    导出 recovered-1.webm 等文件，遇到重名停止。
    #|--out-dir   指定导出目录，默认是当前工作目录。
    #|--help      显示帮助。
    #|
    #|退出码 0 成功，2 参数或输入错误，3 无有效片段，4 导出失败。
  println(usage)
}
