///|
test "packet iterators borrow media, survive report edits, and stop at cuts" {
  let left = head + cluster(1) + live(4) + b"\xa3\x90"
  let right = cluster(9)
  let plan = recover([left, b"", right], keep_prefix=true)
  assert_true(plan.packets(-1) is None && plan.packets(2) is None)
  let one = plan.packets(0).unwrap()
  let two = plan.packets(0).unwrap()
  let first = one.next().unwrap()
  assert_true(first.payload.equal_to_bytes(key[6:].to_owned()))
  assert_true(first.payload.data() == left)
  assert_eq(first.media_offset, 14)
  assert_eq(first.stream, VP8)
  let source = plan.report.segments[0].source
  plan.report.segments.clear()
  let packets = two.to_array()
  assert_true(packets.map(p => p.pts_ms) == [1, 2, 4, 5])
  assert_true(packets.map(p => p.key) == [true, false, true, false])
  for packet in packets {
    let begin = source.first_offset + packet.media_offset
    assert_true(left[begin:begin + packet.payload.length()] == packet.payload)
  }
  assert_eq(one.next().unwrap().pts_ms, 2)
  assert_true(plan.packets(1).unwrap().map(p => p.pts_ms).to_array() == [9, 10])
}

///|
test "alpha is a separate VP8 input at the matching time and access type" {
  let plane = key[6:].to_owned() + marker
  let body = pair(key, plane) +
    pair(delta, delta[6:].to_owned(), reference=b"\xfb\x81\x00")
  let result = recover([alpha_header() + finite(b"\xe7\x81\x00" + body)])
  let inputs = result.packets(0).unwrap().to_array()
  assert_true(inputs.map(p => p.stream) == [VP8, Alpha, VP8, Alpha])
  assert_true(inputs.map(p => p.pts_ms) == [0, 0, 1, 1])
  assert_true(inputs.map(p => p.key) == [true, true, false, false])
  assert_true(inputs[1].payload.equal_to_bytes(plane))
}

///|
test "preserve interleaved Opus packets without Block or SimpleBlock headers" {
  let data = av_header() + av_cluster(1, av_blocks())
  let result = recover([data[:12].to_owned(), data[12:].to_owned()])
  let packets = result.packets(0).unwrap().to_array()
  assert_true(packets.map(p => p.stream) == [Opus, VP8, Opus, Opus, VP8])
  assert_true(packets.map(p => p.pts_ms) == [1, 11, 61, 121, 131])
  assert_true(packets[0].payload.equal_to_bytes(b"\xfb\x03\x11\x22\x33"))
  assert_true(packets[4].payload.equal_to_bytes(delta[6:].to_owned()))
}

///|
test "trace exact source across every byte split and a numbered gap" {
  let a = head + cluster(1) + live(5) + b"\xa3\x90"
  let b = cluster(10)
  for i in 1..<a.length() {
    let chunks = [a[:i].to_owned(), a[i:].to_owned(), b"", b]
    let result = recover(chunks, base=3, keep_prefix=true)
    let numbered = [b"", b"", b""] + chunks
    // The index is owned by the validated plan, not by report arrays.
    result.report.segments[0].clusters.clear()
    result.report.segments.clear()
    for t in [1, 2, 5, 6, 10, 11] {
      let frame = result.frame_at(t).unwrap()
      assert_eq(frame.pts_ms, t)
      assert_eq(frame.segment_index, if t < 10 { 0 } else { 1 })
      assert_eq(frame.key, t is (1 | 5 | 10))
      assert_true(frame.alpha is None)
      let payload = if frame.key { key[6:] } else { delta[6:] }
      assert_true(payload.equal_to_bytes(replay(numbered, frame.source)))
    }
    assert_eq(result.frame_at(4).unwrap().pts_ms, 2)
    for t in [-1, 0, 7, 9, 12, 0x7fffffff] {
      assert_true(result.frame_at(t) is None)
    }
  }
}

///|
test "trace alpha payload including embedded markers, never an outer group" {
  let plane = key[6:].to_owned() + marker
  let group = finite(b"\xe7\x81\x00" + pair(key, plane))
  let body = alpha_header() + group + replace(group, 7, 7)
  let chunks = body.iter().map(b => Bytes::make(1, b)).to_array()
  let plan = recover(chunks)
  for t in [0, 1, 6, 7] {
    let frame = plan.frame_at(t).unwrap()
    assert_eq(frame.pts_ms, if t < 7 { 0 } else { 7 })
    assert_true(replay(chunks, frame.alpha.unwrap()) == plane)
    assert_true(replay(chunks, frame.source) == key[6:].to_owned())
  }
}

///|
test "time lookup ignores audio preroll, continuation audio and audio tail" {
  let first = av_cluster(0, sound(0) + replace(key, 4, 10))
  let middle = av_cluster(60, sound(0))
  let last = av_cluster(120, sound(0) + replace(delta, 4, 10) + sound(60))
  let chunks = [av_header() + first, middle, last]
  let plan = recover(chunks)
  assert_true(plan.frame_at(9) is None)
  assert_eq(plan.frame_at(129).unwrap().pts_ms, 10)
  assert_eq(plan.frame_at(130).unwrap().pts_ms, 130)
  assert_true(!plan.frame_at(130).unwrap().key)
  assert_true(plan.frame_at(131) is None)
  for pkt in plan.packets(0).unwrap() {
    assert_true(pkt.payload.equal_to_bytes(replay(chunks, pkt.source)))
  }
}
