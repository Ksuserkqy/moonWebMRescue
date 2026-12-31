///|
/// av_blocks() ends on Opus at 120 ms and VP8 at 130 ms. Compare the
/// audio timestamps, not the spacing between the last and first pictures.
test "40 and 80 ms stay continuous, 81 ms starts a separate independent pair" {
  let first = av_header() + av_cluster(0, av_blocks())
  for start in [160, 200] {
    let plan = recover([first + av_cluster(start.to_byte(), av_blocks())])
    assert_true(plan.report.gaps.is_empty())
    assert_eq(plan.report.segments.length(), 1)
    assert_eq(plan.report.segments[0].frames, 4)
    assert_eq(plan.report.segments[0].audio.unwrap().packets, 6)
  }
  let second = av_cluster(201, av_blocks())
  let plan = recover([first + second])
  let r = plan.report
  assert_true(r.missing.is_empty())
  assert_eq(r.gaps.length(), 1)
  let g = r.gaps[0]
  assert_true(g.start_ms is None)
  assert_eq(g.resume_ms, Some(211))
  assert_true(g.missing.is_empty() && g.mismatched.is_empty())
  assert_true(g.discarded.is_empty())
  let d = g.discontinuity.unwrap()
  assert_eq(d.reason, "audio_discontinuity")
  assert_eq(d.before_ms, 120)
  assert_eq(d.after_ms, 201)
  assert_eq(r.segments.length(), 2)
  assert_eq(r.segments[1].audio.unwrap().warmup_until_ms, 321)
  assert_true(plan.frame_at(201) is None)
  assert_true(plan.frame_at(211).unwrap().key)
  assert_true(plan.output(0) == recover([first]).output(0))
  assert_true(plan.output(1) == recover([av_header() + second]).output(0))
}

///|
test "restart survives every adjacent split but cannot bridge an empty slot or torn tail" {
  let first = av_header() + av_cluster(0, av_blocks())
  let hidden = sound(0, packet=b"\xfb\x03" + marker + b"\x01\x02")
  let second = av_cluster(
    210,
    hidden +
    replace(key, 4, 10) +
    sound(60) +
    sound(120) +
    replace(delta, 4, 130),
  )
  let expected = recover([av_header() + second]).output(0).unwrap()
  for i in 0..<second.length() {
    let left = first + second[:i].to_owned()
    let right = second[i:].to_owned()
    let chunks = [left, right]
    let plan = recover(chunks)
    assert_true(plan.output(1) == Some(expected))
    assert_eq(plan.report.gaps[0].discontinuity.unwrap().after_ms, 210)
    assert_true(replay(chunks, plan.report.segments[1].source) == second)
    for p in plan.packets(1).unwrap() {
      assert_true(p.payload.equal_to_bytes(replay(chunks, p.source)))
    }
    assert_true(recover([left], keep_prefix=true).output(1) is None)
    let hole = recover([left, b"", right])
    assert_true(hole.report.gaps[0].missing == [1])
    assert_true(hole.report.gaps[0].discontinuity is None)
    assert_eq(hole.output(1) is Some(_), i == 0)
  }
}

///|
test "a restart cannot reuse a predictor, a warmup or an invalid audio interval" {
  let first = av_header() + av_cluster(0, av_blocks())
  let tail = sound(60) + sound(120) + replace(delta, 4, 130)
  let huge = b"\xa3\x01\xff\xff\xff\xff\xff\xff\xfe"
  for
    bad in [
      av_cluster(100, av_blocks()),
      av_cluster(159, av_blocks()),
      av_cluster(210, sound(0) + delta + tail),
      av_cluster(210, key + sound(0) + sound(60) + replace(delta, 4, 130)),
      av_cluster(210, key + sound(0) + sound(60) + sound(120)),
      av_cluster(
        210,
        key + sound(0) + sound(81) + sound(141) + replace(delta, 4, 150),
      ),
      av_cluster(210, key + sound(0) + huge + startup_cluster(500, av_blocks())),
      marker +
      b"\x01\xff\xff\xff\xff\xff\xff\xfe" +
      av_cluster(210, av_blocks()),
    ] {
    let plan = recover([first + bad], keep_prefix=true)
    assert_true(plan.output(0) == recover([first]).output(0))
    assert_true(plan.output(1) is None)
    assert_true(plan.report.gaps[0].discontinuity is None)
    assert_true(!plan.report.gaps[0].discarded.is_empty())
  }
}

///|
test "each clock break resets both tracks and may warm up across complete clusters" {
  let first = av_header() + av_cluster(0, av_blocks())
  let second = av_cluster(201, av_blocks())
  // The keyframe precedes the next Opus packet. The gap exceeds 180 ms
  // across the cut, while both clocks remain close within the new segment.
  let third = startup_cluster(600, key + sound(10) + sound(70))
  let tail = startup_cluster(730, sound(0) + replace(delta, 4, 10))
  let plan = recover([first + second + third + tail])
  let r = plan.report
  assert_eq(r.segments.length(), 3)
  assert_eq(r.gaps.length(), 2)
  assert_eq(r.gaps[0].discontinuity.unwrap().after_ms, 201)
  let g = r.gaps[1]
  assert_true(g.discarded.is_empty() && g.missing.is_empty())
  assert_eq(g.resume_ms, Some(600))
  assert_eq(g.discontinuity.unwrap().before_ms, 321)
  assert_eq(g.discontinuity.unwrap().after_ms, 610)
  assert_eq(r.segments[2].audio.unwrap().warmup_until_ms, 730)
  assert_true(plan.output(2) == recover([av_header() + third + tail]).output(0))
  let times = plan.frame_packets(740).unwrap().map(p => p.pts_ms).to_array()
  assert_true(times == [600, 740])
}

///|
test "video-only restart waits for actual Opus timestamps before reporting a break" {
  let first = av_header() + av_cluster(0, av_blocks())
  let resumed = startup_cluster(500, key)
  let pending = recover([first + resumed])
  assert_true(pending.output(1) is None)
  assert_true(pending.report.gaps[0].discontinuity is None)
  assert_eq(
    pending.report.gaps[0].discarded[0].reason,
    "insufficient_av_warmup",
  )
  let next = startup_tail(530)
  let plan = recover([first + resumed + next])
  assert_true(
    plan.output(1) == recover([av_header() + resumed + next]).output(0),
  )
  let gap = plan.report.gaps[0]
  assert_eq(gap.resume_ms, Some(500))
  assert_eq(gap.discontinuity.unwrap().after_ms, 530)
  assert_eq(gap.discontinuity.unwrap().before_ms, 120)
  assert_true(plan.frame_at(499) is None)
}
