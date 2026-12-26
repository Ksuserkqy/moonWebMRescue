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
