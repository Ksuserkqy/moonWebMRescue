///|
/// Two-byte Cluster times for the delayed-track boundary tests.
fn startup_cluster(ms : Int32, blocks : Bytes) -> Bytes {
  let time = Bytes::from_array([(ms >> 8).to_byte(), (ms & 255).to_byte()])
  finite(b"\xe7\x82" + time + blocks)
}

///|
/// Video continues from the preceding Cluster. No independent restart here.
fn startup_tail(ms : Int32) -> Bytes {
  startup_cluster(
    ms,
    sound(0) +
    replace(delta, 4, 0) +
    sound(60) +
    sound(120) +
    replace(delta, 4, 130),
  )
}

///|
test "continuous video before Opus keeps its original packets up to a 1000 ms start" {
  let mut lead = av_cluster(0, key + replace(delta, 4, 180))
  for ms in [360, 540, 720, 900] {
    lead = lead + startup_cluster(ms, replace(delta, 4, 0))
  }
  let chunks = [av_header() + lead, startup_tail(1000)]
  let plan = recover(chunks)
  assert_true(plan.report.gaps.is_empty())
  let s = plan.report.segments[0]
  let a = s.audio.unwrap()
  assert_eq(s.frames, 8)
  assert_eq(s.start_ms, 0)
  assert_eq(a.start_ms, 1000)
  assert_eq(a.warmup_until_ms, 1120)
  assert_eq(a.packets, 3)
  let times = plan.frame_packets(1130).unwrap().map(p => p.pts_ms).to_array()
  assert_true(times == [0, 180, 360, 540, 720, 900, 1000, 1130])
  for p in plan.packets(0).unwrap() {
    assert_true(p.payload.equal_to_bytes(replay(chunks, p.source)))
  }
  let output = plan.output(0).unwrap()
  assert_true(recover([output]).output(0) == Some(output))
  assert_true(recover([chunks[0], startup_tail(1001)]).output(0) is None)
}

///|
test "late Opus needs continuous video and a complete warmup, even across split markers" {
  let lead = av_header() + av_cluster(0, key + replace(delta, 4, 180))
  let tail = startup_tail(360)
  let expected = recover([lead + tail]).output(0).unwrap()
  for i in 0..<tail.length() {
    let first = lead + tail[:i].to_owned()
    let last = tail[i:].to_owned()
    assert_true(recover([first], keep_prefix=true).output(0) is None)
    assert_true(recover([first, last]).output(0) == Some(expected))
    assert_true(recover([first, b"", last]).output(0) is None)
  }
  let broken = av_header() + av_cluster(0, key + replace(delta, 4, 181))
  assert_true(recover([broken, tail]).output(0) is None)
  assert_true(recover([lead, startup_tail(361)]).output(0) is None)
  let short = startup_cluster(360, sound(0) + replace(delta, 4, 0) + sound(60))
  assert_true(recover([lead + short]).output(0) is None)
  let ends_early = startup_cluster(479, replace(delta, 4, 0) + sound(1))
  assert_true(recover([lead + short + ends_early]).output(0) is None)
  let late = startup_cluster(661, replace(delta, 4, 0))
  let result = recover([lead + tail + late + startup_cluster(700, av_blocks())])
  assert_true(result.output(0) == Some(expected))
  assert_eq(result.report.gaps[0].discarded[0].reason, "av_skew")
  assert_eq(result.report.segments[1].start_ms, 710)
}

///|
test "an unconfirmed video lead never consumes the next independent pair" {
  let pictures = key + replace(delta, 4, 120)
  let restart = startup_cluster(600, av_blocks())
  let expected = recover([av_header() + restart]).output(0).unwrap()
  // 600 ms is too far from the last picture or audio packet in each
  // opening. The second Cluster has its own keyframe and warmup.
  for
    blocks in [
      pictures,
      pictures + replace(delta, 4, 210),
      pictures + sound(200),
    ] {
    let pending = av_cluster(0, blocks)
    let chunks = [av_header() + pending, restart]
    let plan = recover(chunks)
    assert_true(plan.output(0) == Some(expected) && plan.output(1) is None)
    assert_true(plan.frame_at(210) is None)
    assert_eq(plan.report.segments[0].start_ms, 610)
    assert_eq(plan.report.gaps[0].resume_ms, Some(610))
    assert_true(
      replay(chunks, plan.report.gaps[0].discarded[0].source) == pending,
    )
  }
}

///|
test "a late start is unavailable after a gap, a rejected Cluster or a nonzero origin" {
  let header = av_header()
  let delayed = av_cluster(0, key + replace(delta, 4, 120)) + startup_tail(240)
  let shifted = av_cluster(1, key + replace(delta, 4, 120)) + startup_tail(241)
  let restart = startup_cluster(600, av_blocks())
  let expected = recover([header + restart]).output(0).unwrap()
  for
    chunks in [
      [header, b"", delayed + restart],
      [header + av_cluster(0, b"") + delayed + restart],
      [header + shifted + restart],
      [header + av_cluster(0, key) + b"\xec\x80" + delayed + restart],
    ] {
    let plan = recover(chunks, keep_prefix=true)
    assert_true(plan.output(0) == Some(expected) && plan.output(1) is None)
    assert_true(plan.frame_at(0) is None && plan.frame_at(240) is None)
  }
  // The exception is asymmetric. Opus cannot lead the first picture by 181 ms.
  let front = sound(0) + sound(60) + sound(120) + sound(180)
  let allowed = av_cluster(0, front + replace(key, 4, 180))
  assert_true(recover([header, b"", allowed]).output(0) is Some(_))
  assert_true(
    recover([header + av_cluster(0, front + replace(key, 4, 181))]).output(0)
    is None,
  )
}

///|
test "opaque markers and malformed Opus blocks cannot manufacture a late start" {
  let hidden = sound(200, packet=b"\xfb\x03" + marker + b"\x01\x02")
  let first = marker + b"\xff\xe7\x81\x00" + key + replace(delta, 4, 120)
  let tail = startup_cluster(
    260,
    sound(0) + replace(delta, 4, 0) + sound(60) + replace(delta, 4, 70),
  )
  let input = av_header() + first + hidden + tail
  let plan = recover([input])
  assert_eq(plan.report.segments[0].clusters.length(), 2)
  assert_eq(plan.report.segments[0].audio.unwrap().start_ms, 200)
  for
    invalid in [
      b"\xa3\x01\xff\xff\xff\xff\xff\xff\xfe",
      sound(200, packet=b"\xfb\x03"),
      sound(221),
    ] {
    assert_true(
      recover([av_header() + first + invalid + tail]).output(0) is None,
    )
  }
  let overflow = finite(b"\xe7\x84\x7f\xff\xff\xff" + key + sound(1))
  assert_true(recover([av_header() + overflow]).output(0) is None)
}

///|
test "Opus onset counts earlier video only and preserves the encoded source" {
  let paired = key + sound(0) + sound(60) + sound(120) + replace(delta, 4, 130)
  let delayed = key +
    replace(delta, 4, 90) +
    sound(90) +
    sound(150) +
    sound(210) +
    replace(delta, 4, 220)
  for
    (blocks, offset, count) in [
      (av_blocks(), -10, 0),
      (paired, 0, 0),
      (delayed, 90, 1),
    ] {
    let raw = av_header() + av_cluster(0, blocks)
    let first = recover([raw]).report.segments[0].onset.unwrap().first_packet
    let cut = first.first_offset + 1
    let chunks = [raw[:cut].to_owned(), raw[cut:].to_owned()]
    let onset = recover(chunks).report.segments[0].onset.unwrap()
    assert_eq(onset.offset_ms, offset)
    assert_eq(onset.leading_frames, count)
    assert_eq(onset.first_packet.last_chunk, 1)
    assert_true(replay(chunks, onset.first_packet) == b"\xfb\x03\x11\x22\x33")
  }
}
