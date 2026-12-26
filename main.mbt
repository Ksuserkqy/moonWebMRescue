///|
fn describe(ms : Int32?) -> String {
  match ms {
    Some(value) => "\{value} ms"
    None => "未知"
  }
}

///|
fn main {
  let plan = @rescue.recover(parts())
  let report = plan.report
  for i in report.missing {
    println("分片 \{i} 缺失")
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
  for i, segment in report.segments {
    for group in segment.clusters {
      println(
        "  完整视频簇从 \{group.start_ms} 毫秒开始，有 \{group.frames} 帧",
      )
    }
    let s = segment.source
    println(
      "片段 \{i+1} 保留 \{segment.frames} 帧，来源 [\{s.first_chunk}:\{s.first_offset}, \{s.last_chunk}:\{s.end_offset})",
    )
    if exporting() && plan.output(i) is Some(data) {
      write_output(i + 1, data)
    }
  }
  println("已通过结构校验，尚未验证解码。")
}
