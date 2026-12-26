///|
fn main {
  let (runs, missing) = parts()
  for i in missing {
    println("分片 \{i} 缺失")
  }
  guard runs.length() > 0 &&
    runs[0].find(b"\x1a\x45\xdf\xa3") == Some(0) &&
    !missing.contains(0) else {
    println("缺少录制头部，无法导出")
    return
  }
  guard groups(runs[0]).get(0) is Some(first) else {
    println("首段无有效起点")
    return
  }
  let header = runs[0][:first.start].to_owned()
  for i, run in runs {
    let valid = groups(run)
    let mut data = header
    let mut total = 0
    for g in valid {
      println("  完整视频簇从 \{g.ms} 毫秒开始，有 \{g.frames} 帧")
      data = data + run[g.start:g.end].to_owned()
      total += g.frames
    }
    if total > 0 {
      println("片段 \{i+1} 保留 \{total} 帧")
      export_if_requested(i + 1, data)
    }
  }
}
