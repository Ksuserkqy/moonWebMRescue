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
      assert_true(plan.frame_window(time).exact == Some(frame))
      let seek = plan.frame_packets(time).unwrap().to_array()
      assert_eq(seek.length(), n % 5 + 1)
      for j, step in seek {
        let original = packets[n - n % 5 + j]
        assert_eq(step.key, j == 0)
        assert_eq(step.pts_ms, original.pts_ms)
        assert_true(
          step.payload == original.payload && step.source == original.source,
        )
      }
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

///|
test "all subsets and arrival orders agree with explicitly placed slots" {
  let first = 0x7fffffff - 5
  let parts = [part0, part1, b"", part3, part4]
  let slots = Array::make(5, b"")
  let received : Array[(Int32, Bytes)] = []
  let mut checked = 0
  fn visit() -> Unit raise {
    for keep_prefix in [false, true] {
      let ordered = @rescue.recover(slots, base=first, keep_prefix~)
      let plan = @rescue.recover_numbered(
        received,
        first~,
        last=first + 4,
        keep_prefix~,
      ).unwrap()
      assert_true(plan.report == ordered.report)
      for i in 0..<ordered.report.segments.length() {
        assert_true(plan.output(i) == ordered.output(i))
      }
      assert_true(plan.frame_at(2200) is None)
      assert_true(plan.frame_at(3150) == ordered.frame_at(3150))
      checked += 1
    }
    for i in [0, 1, 3, 4] {
      if slots[i].is_empty() {
        slots[i] = parts[i]
        received.push((first + i, parts[i]))
        visit()
        ignore(received.pop())
        slots[i] = b""
      }
    }
  }
  visit()
  // (1 + 4 + 12 + 24 + 24) possible delivery histories, in two modes.
  assert_eq(checked, 130)
}
