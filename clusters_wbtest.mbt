///|
fn parts() -> Array[Bytes] {
  read_capture(Manifest("fixtures/capture.json")).unwrap().chunks
}

///|
test "missing part drops incomplete cluster only" {
  let plan = @rescue.recover(parts())
  let r = plan.report
  assert_true(r.missing == [2] && r.segments.length() == 2)
  assert_true(r.segments[0].clusters.map(g => g.start_ms) == [0, 1000])
  assert_true(r.segments[1].clusters.map(g => g.start_ms) == [3000, 4000])
  for i, s in r.segments {
    assert_eq(s.frames, 10)
    for g in s.clusters {
      assert_eq(g.frames, 5)
    }
    let output = plan.output(i).unwrap()
    let again = @rescue.recover([output])
    assert_true(again.output(0) == Some(output))
  }
  assert_eq(r.gaps.length(), 1)
  assert_eq(r.gaps[0].start_ms, Some(2000))
  assert_eq(r.gaps[0].resume_ms, Some(3000))
  assert_true(plan.output(-1) is None && plan.output(2) is None)
}

///|
test "split marker links real adjacent chunks only" {
  let chunks = parts()
  let r = @rescue.recover(chunks, base=100).report
  let s = r.segments[1].source
  assert_eq(s.first_chunk, 103)
  assert_eq(s.first_offset, chunks[3].length() - 2)
  assert_eq(s.last_chunk, 104)
  assert_eq(s.end_offset, chunks[4].length())
  let split = @rescue.recover([chunks[0], b"", chunks[3], b"", chunks[4]])
  assert_eq(split.report.segments[1].start_ms, 4000)
}

///|
test "real Chrome packet ranges stay inside output bytes for all loss positions" {
  for name in ["opaque", "alpha", "voyage", "av"] {
    let input = read_capture(Manifest("fixtures/chrome/\{name}/capture.json")).unwrap()
    let chunks = input.chunks
    for gap in -1..<chunks.length() {
      let slots = chunks.copy()
      if gap >= 0 {
        slots[gap] = b""
      }
      for keep_prefix in [false, true] {
        let plan = @rescue.recover(slots, keep_prefix~)
        for index, segment in plan.report.segments {
          let file = plan.output(index).unwrap()
          let base = file.length() - segment.source.bytes
          let mut video = 0
          let mut alpha = 0
          let mut audio = 0
          let mut last = -1
          let mut last_key = false
          for packet in plan.packets(index).unwrap() {
            let start = base + packet.media_offset
            assert_true(
              start >= base &&
              file[start:start + packet.payload.length()] == packet.payload,
            )
            match packet.stream {
              VP8 => {
                if video == 0 {
                  assert_true(packet.key)
                  assert_eq(packet.pts_ms, segment.start_ms)
                }
                video += 1
                last = packet.pts_ms
                last_key = packet.key
              }
              Alpha => {
                alpha += 1
                assert_eq(packet.pts_ms, last)
                assert_eq(packet.key, last_key)
              }
              Opus => audio += 1
            }
          }
          assert_eq(video, segment.frames)
          assert_eq(last, segment.last_ms)
          assert_eq(alpha, if name == "alpha" { video } else { 0 })
          assert_eq(audio, segment.audio.map(a => a.packets).unwrap_or(0))
        }
      }
    }
  }
}
