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
