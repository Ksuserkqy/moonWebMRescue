///|
test "recover and trace every packet through the public API" {
  let plan = sample()
  assert_true(plan.report.missing == [2])
  assert_true(plan.frame_at(2200) is None)
  assert_true(plan.frame_at(4801) is None)
  let parts = [part0, part1, b"", part3, part4]
  for i in 0..<2 {
    let packets = plan.packets(i).unwrap().to_array()
    assert_eq(packets.length(), 10)
    for n, packet in packets {
      let time = i * 3000 + n * 200
      let frame = plan.frame_at(time).unwrap()
      assert_eq(frame.pts_ms, time)
      assert_eq(frame.segment_index, i)
      assert_true(frame.source == packet.source)
      let s = packet.source
      let mut bytes = b""
      for j in s.first_chunk..<=s.last_chunk {
        assert_true(j != 2)
        let start = if j == s.first_chunk { s.first_offset } else { 0 }
        let end = if j == s.last_chunk {
          s.end_offset
        } else {
          parts[j].length()
        }
        bytes = bytes + parts[j][start:end].to_owned()
      }
      assert_true(packet.payload.equal_to_bytes(bytes))
      if n < 9 {
        assert_true(plan.frame_at(time + 199) == Some(frame))
      }
    }
  }
}
