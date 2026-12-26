///|
/// Small structural fixtures only. The browser fixture exercises real decoding.
fn av_header(extra~ : Bytes = b"", settings_extra~ : Bytes = b"") -> Bytes {
  let private = tagged(
    b"\x63\xa2", b"OpusHead\x01\x01\x00\x00\x80\xbb\x00\x00\x00\x00\x00",
  )
  let sound = tagged(
    b"\xe1",
    b"\xb5\x84\x47\x3b\x80\x00\x9f\x81\x01" + settings_extra,
  )
  let opus = tagged(
    b"\xae",
    b"\xd7\x81\x02\x83\x81\x02\x86\x86A_OPUS" + private + sound + extra,
  )
  ebml + info + tagged(b"\x16\x54\xae\x6b", entry + opus)
}

///|
fn sound(ms : Byte, packet~ : Bytes = b"\xfb\x03\x11\x22\x33") -> Bytes {
  tagged(b"\xa3", b"\x82\x00" + Bytes::make(1, ms) + b"\x80" + packet)
}

///|
fn av_cluster(ms : Byte, blocks : Bytes) -> Bytes {
  finite(b"\xe7\x81" + Bytes::make(1, ms) + blocks)
}

///|
fn av_blocks() -> Bytes {
  sound(0) +
  replace(key, 4, 10) +
  sound(60) +
  sound(120) +
  replace(delta, 4, 130)
}

///|
test "interleaved audio may lead the first video key and span an audio-only cluster" {
  let start = av_cluster(0, sound(0) + replace(key, 4, 10))
  let audio = av_cluster(60, sound(0))
  let end = av_cluster(120, sound(0) + replace(delta, 4, 10))
  let data = av_header() + start + audio + end
  let plan = recover([data])
  let r = plan.report
  assert_eq(r.audio.unwrap().track, 2)
  let s = r.segments[0]
  assert_eq(s.start_ms, 10)
  assert_eq(s.last_ms, 130)
  assert_eq(s.audio.unwrap().packets, 3)
  assert_eq(s.audio.unwrap().warmup_until_ms, 120)
  assert_true(s.clusters.map(c => c.audio_packets) == [1, 1, 1])
  assert_true(
    s.clusters.map(c => c.starts_with_keyframe) == [true, false, false],
  )
  assert_true(s.clusters.map(c => c.frames) == [1, 0, 1])
  assert_true(recover([plan.output(0).unwrap()]).output(0) == plan.output(0))
  for i in 0..<data.length() {
    let first = data[:i].to_owned()
    assert_true(recover([first], keep_prefix=true).output(0) is None)
    if i > 0 {
      assert_true(
        recover([first, data[i:].to_owned()]).output(0) == plan.output(0),
      )
    }
  }
}

///|
test "a gap clears video and Opus history; only a new independent pair can resume" {
  let before = av_header() + av_cluster(0, sound(0) + key + sound(60))
  let dependent = av_cluster(120, sound(0) + delta)
  let restart = av_cluster(190, av_blocks())
  let result = recover([before, b"", dependent + restart], keep_prefix=true)
  assert_eq(result.report.segments.length(), 1)
  assert_eq(result.report.segments[0].start_ms, 200)
  assert_eq(result.report.segments[0].audio.unwrap().start_ms, 190)
  assert_eq(result.report.gaps.length(), 1)
  assert_true(result.report.gaps[0].missing == [1])
  assert_eq(result.report.gaps[0].resume_ms, Some(200))
  assert_eq(result.report.gaps[0].discarded[0].reason, "insufficient_av_warmup")
  assert_true(result.output(0) == recover([av_header() + restart]).output(0))
  let live_av = av_header() +
    marker +
    b"\xff\xe7\x81\x00" +
    av_blocks() +
    b"\xa3"
  assert_true(recover([live_av], keep_prefix=true).output(0) is None)
}

///|
test "reject unsupported Opus headers, gain, pre-skip, track aliasing, delay and rate" {
  let header = av_header()
  let id = header.find(b"OpusHead").unwrap()
  for
    invalid in [
      replace(header, id, 0),
      replace(header, id + 9, 2),
      replace(header, id + 10, 1),
      replace(header, id + 12, 0),
      replace(header, id + 16, 1),
      replace(header, header.find(b"\xd7\x81\x02").unwrap() + 2, 1),
      replace(header, header.find(b"\xb5\x84").unwrap() + 2, 0),
      av_header(extra=b"\x56\xaa\x81\x01"),
      av_header(extra=b"\x56\xbb\x81\x00"),
      av_header(extra=b"\x6d\x80\x80"),
    ] {
    let plan = recover([invalid + av_cluster(0, av_blocks())])
    assert_true(plan.report.error == Some("unsupported_tracks"))
    assert_true(plan.output(0) is None)
  }
}

///|
test "reject invalid Opus packets, flags, unknown tracks and skew" {
  let tail = sound(60) + sound(120) + replace(delta, 4, 130)
  for
    bad in [
      sound(0, packet=b"\xfb\x83\x01\xff"),
      b"\xa3\x01\xff\xff\xff\xff\xff\xff\xfe",
      sound(0, packet=b"\xfb\x03"),
      sound(0, packet=b"\xf8\x11"),
      sound(0, packet=b"\xff\x03\x11\x22\x33"),
      replace(sound(0), 2, 0x83),
      replace(sound(0), 5, 0x82),
      replace(sound(0), 5, 0),
      replace(sound(0), 1, 0xfe),
      replace(sound(0), 1, 0xff),
    ] {
    let data = av_header() + av_cluster(0, key + bad + tail)
    assert_true(recover([data]).output(0) is None)
  }
  for
    bad in [
      key + sound(0) + sound(10) + sound(120) + replace(delta, 4, 130),
      sound(0) + key + sound(90) + sound(120) + replace(delta, 4, 130),
      key + sound(0) + sound(0) + tail,
      delta + sound(0) + tail,
      replace(key, 6, 0x20) + sound(0) + tail,
      replace(key, 5, 0x88) + sound(0) + tail,
      key +
      sound(0) +
      sound(60) +
      sound(120) +
      replace(replace(delta, 4, 130), 6, 0x21),
      key + replace(delta, 4, 100) + sound(181) + sound(230),
      key +
      sound(0) +
      sound(60) +
      sound(120) +
      sound(181) +
      replace(delta, 4, 200),
    ] {
    assert_true(recover([av_header() + av_cluster(0, bad)]).output(0) is None)
  }
  let hidden = sound(0, packet=b"\xfb\x03" + marker + b"\x01\x02")
  let intact = av_header() + marker + b"\xff\xe7\x81\x00" + key + hidden + tail
  let r = recover([intact]).report
  assert_eq(r.segments[0].frames, 2)
  assert_true(r.gaps.is_empty())
}

///|
test "Chrome audio settings accept explicit defaults exactly once" {
  let delay = b"\x56\xaa\x81\x00"
  let preroll = b"\x56\xbb\x84\x04\xc4\xb4\x00"
  let depth = b"\x62\x64\x81\x20"
  let id = b"\x73\xc5\x81\x02\xec\x80"
  let good = av_header(extra=delay + preroll + id, settings_extra=depth)
  let media = av_cluster(0, av_blocks())
  let plan = recover([good + media])
  assert_eq(plan.report.audio.unwrap().channels, 1)
  assert_eq(plan.report.segments[0].audio.unwrap().warmup_until_ms, 120)
  let output = plan.output(0).unwrap()
  assert_true(recover([output]).output(0) == Some(output))
  for
    bad in [
      av_header(extra=delay + delay),
      av_header(extra=preroll + preroll),
      av_header(extra=b"\xd7\x81\x02"),
      av_header(extra=b"\x86\x86A_OPUS"),
      av_header(extra=b"\xe1\x80"),
      av_header(settings_extra=depth + depth),
      av_header(settings_extra=b"\x62\x64\x81\x10"),
      av_header(settings_extra=b"\x78\xb5\x80"),
    ] {
    let rejected = recover([bad + media])
    assert_eq(rejected.report.error, Some("unsupported_tracks"))
    assert_true(rejected.output(0) is None)
  }
}

///|
test "bad dual-track timing and empty Opus frames cannot seed a later cut" {
  let restart = av_cluster(200, av_blocks())
  let expected = recover([av_header() + restart]).output(0)
  for
    example in [
      (finite(key + sound(0)), "invalid_timecode"),
      (av_cluster(0, b""), "empty_cluster"),
      (av_cluster(0, sound(0) + replace(key, 5, 0x82)), "unsupported_flags"),
      (av_cluster(0, key + sound(0) + key), "invalid_timestamp"),
      (
        av_cluster(0, key + sound(0, packet=b"\xfb\x83\x01\x02\x11\x22\x33")),
        "invalid_opus",
      ),
      (av_cluster(0, key + sound(0) + sound(81)), "audio_discontinuity"),
    ] {
    let (bad, reason) = example
    let plan = recover([av_header() + bad + restart], keep_prefix=true)
    assert_eq(plan.report.gaps[0].discarded[0].reason, reason)
    assert_eq(plan.report.segments[0].start_ms, 210)
    assert_eq(plan.report.segments[0].audio.unwrap().warmup_until_ms, 320)
    assert_true(plan.output(0) == expected && plan.output(1) is None)
  }
  let start = av_header() + av_cluster(0, av_blocks())
  let plan = recover([start, b"", av_cluster(130, av_blocks()) + restart])
  assert_eq(plan.report.gaps[0].discarded[0].reason, "invalid_timestamp")
  assert_true(plan.output(1) == expected)
}
