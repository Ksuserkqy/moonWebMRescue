///|
test "strict video neighbors match a linear scan even for missing slots and uneven times" {
  for mask in 0..<16 {
    let chunks = [head]
    for i in 0..<4 {
      chunks.push(
        if (mask & (1 << i)) == 0 {
          cluster((i * i + i).to_byte())
        } else {
          b""
        },
      )
    }
    let plan = recover(chunks, base=17)
    let times = []
    for i, _ in plan.report.segments {
      for p in plan.packets(i).unwrap() {
        times.push(p.pts_ms)
      }
    }
    plan.report.segments.clear()
    for t in -1..<=15 {
      let w = plan.frame_window(t)
      assert_eq(
        w.before.map(f => f.pts_ms),
        times.iter().filter(n => n < t).last(),
      )
      assert_eq(w.after.map(f => f.pts_ms), times.iter().find_first(n => n > t))
      assert_eq(
        w.exact.map(f => f.pts_ms),
        times.iter().find_first(n => n == t),
      )
      assert_eq(plan.frame_packets(t) is Some(_), times.contains(t))
      if w.exact is Some(p) {
        assert_true(p.source.first_chunk >= 18 && p.source.last_chunk <= 21)
        assert_true(
          p.source == plan.frame_packets(t).unwrap().last().unwrap().source,
        )
      }
    }
  }
}

///|
test "fresh packet cursors follow predictions across clusters and start at the closest keyframe" {
  // The second keyframe starts inside a Cluster. One packet spans two chunks.
  let mixed = finite(
    b"\xe7\x81\x06" +
    replace(delta, 4, 0) +
    replace(key, 4, 1) +
    replace(delta, 4, 2),
  )
  let raw = head +
    cluster(0) +
    predicted_cluster(4) +
    mixed +
    predicted_cluster(9)
  let split = raw.length() - 2
  let plan = recover([
    raw[:split].to_owned(),
    raw[split:].to_owned(),
    b"",
    predicted_cluster(12) + cluster(17),
  ])
  let chain = plan.frame_packets(6).unwrap()
  let nearer = plan.frame_packets(10).unwrap()
  assert_true(nearer.map(p => p.pts_ms).to_array() == [7, 8, 9, 10])
  assert_true(chain.map(p => p.pts_ms).to_array() == [0, 1, 4, 5, 6])
  assert_true(
    plan.frame_packets(7).unwrap().map(p => p.pts_ms).to_array() == [7],
  )
  assert_true(plan.frame_packets(12) is None && plan.frame_at(13) is None)
  let gap = plan.frame_window(13)
  assert_eq(gap.before.unwrap().pts_ms, 10)
  assert_eq(gap.before.unwrap().source.first_chunk, 0)
  assert_eq(gap.before.unwrap().source.last_chunk, 1)
  assert_eq(gap.after.unwrap().pts_ms, 17)
  assert_true(gap.after.unwrap().key && gap.exact is None)
  assert_true(
    plan.frame_packets(18).unwrap().map(p => p.pts_ms).to_array() == [17, 18],
  )
}

///|
test "navigation never steps through Opus and keeps the exact paired alpha" {
  let first = av_cluster(0, sound(0) + replace(key, 4, 10))
  let middle = av_cluster(60, sound(0))
  let last = av_cluster(120, sound(0) + replace(delta, 4, 10) + sound(60))
  let av = recover([av_header() + first, middle, last])
  let w = av.frame_window(60)
  assert_eq(w.before.unwrap().pts_ms, 10)
  assert_eq(w.after.unwrap().pts_ms, 130)
  assert_true(av.frame_packets(60) is None && w.exact is None)
  assert_true(
    av.frame_packets(130).unwrap().map(p => p.pts_ms).to_array() == [10, 130],
  )
  let group = pair(key, key[6:].to_owned() + marker) +
    pair(delta, delta[6:].to_owned(), reference=b"\xfb\x81\x00")
  let alpha = recover([alpha_header() + finite(b"\xe7\x81\x00" + group)])
  let both = alpha.frame_packets(1).unwrap().to_array()
  assert_true(both.map(p => p.stream) == [VP8, Alpha, VP8, Alpha])
  let edge = alpha.frame_window(1)
  assert_true(edge.before.unwrap().alpha == Some(both[1].source))
  assert_true(edge.exact.unwrap().alpha == Some(both[3].source))
  assert_true(edge.after is None)
}

///|
test "no interpolation at the signed timestamp bounds or past a partial prefix" {
  let plan = recover([head + live(0) + b"\xa3\x90", b""], keep_prefix=true)
  assert_eq(plan.frame_window(0x7fffffff).before.unwrap().pts_ms, 1)
  assert_eq(plan.frame_window(-2147483648).after.unwrap().pts_ms, 0)
  assert_true(plan.frame_packets(2) is None)
  assert_true(plan.frame_window(1).after is None)
  let empty = recover([b"", cluster(0)])
  assert_true(
    empty.frame_window(0) == { before: None, exact: None, after: None, },
  )
  assert_true(empty.frame_packets(0) is None)
  let max = recover([head + finite(b"\xe7\x84\x7f\xff\xff\xfe" + key + delta)])
  let w = max.frame_window(0x7fffffff)
  assert_eq(w.before.unwrap().pts_ms, 0x7ffffffe)
  assert_eq(w.exact.unwrap().pts_ms, 0x7fffffff)
  assert_true(w.after is None)
  assert_eq(max.frame_packets(0x7fffffff).unwrap().count(), 2)
}
