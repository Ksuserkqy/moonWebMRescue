///|
/// Keep the empty slot. The first Cluster ID after the gap is split across
/// slots 3 and 4. The library never reads the file system.
fn sample() -> @rescue.Recovery {
  @rescue.recover([part0, part1, b"", part3, part4])
}

///|
fn main {
  let plan = sample()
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
