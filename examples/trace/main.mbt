///|
/// Chunk 2 never arrived. The next Cluster ID straddles chunks 3 and 4.
/// The original bounds come from the recorder, independently of arrival order.
fn sample() -> @rescue.Recovery {
  @rescue.recover_numbered(
    [(4, part4), (1, part1), (0, part0), (3, part3)],
    first=0,
    last=4,
  ).unwrap()
}

///|
fn main {
  let plan = sample()
  let gap = plan.frame_window(2200)
  if gap.before is Some(left) && gap.after is Some(right) {
    for frame in [left, right] {
      let packets = plan.frame_packets(frame.pts_ms).unwrap()
      let times = packets.map(p => p.pts_ms.to_string()).join(" -> ")
      println("Decode to \{frame.pts_ms} ms using \{times}")
    }
  }
  for time in [0, 2200, 3000, 3150] {
    match plan.frame_at(time) {
      None => println("\{time} ms -> no retained frame")
      Some(frame) => {
        let s = frame.source
        println(
          "\{time} ms -> segment \{frame.segment_index+1}, PTS \{frame.pts_ms} ms, [\{s.first_chunk}:\{s.first_offset}, \{s.last_chunk}:\{s.end_offset}), \{s.bytes} bytes",
        )
      }
    }
  }
}
