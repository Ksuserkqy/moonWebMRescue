///|
test "a loss profile isolates each slot and preserves existing holes and numbering" {
  let chunks = [head + cluster(0), b"", live(10), cluster(20)]
  let before = chunks.copy()
  let profile = loss_profile(chunks, base=41).unwrap()
  assert_true(chunks == before)
  assert_true(profile.missing == [42])
  assert_true(profile.trials.map(t => t.chunk) == [41, 43, 44])
  assert_eq(profile.whole.frames, 6)
  assert_eq(profile.whole.segments, 2)
  assert_eq(profile.trials[0].whole.error, Some("missing_header"))
  assert_eq(profile.trials[1].whole.frames, 4)
  for t in profile.trials {
    let isolated = before.copy()
    isolated[t.chunk - 41] = b""
    for keep_prefix in [false, true] {
      let report = recover(isolated, base=41, keep_prefix~).report
      let trial = if keep_prefix { t.prefix } else { t.whole }
      assert_eq(trial.segments, report.segments.length())
      assert_eq(trial.error, report.error)
      assert_eq(
        trial.frames,
        report.segments.fold(init=0, fn(n, s) { n + s.frames }),
      )
    }
  }
}

///|
test "anchored interrupted cluster and audio are evaluated under actual policies" {
  let p = loss_profile([head + live(0), cluster(10)]).unwrap()
  assert_eq(p.trials[1].whole.frames, 0)
  assert_eq(p.trials[1].prefix.frames, 2)
  let prefix_only = loss_profile([head, live(0), b""]).unwrap()
  assert_eq(prefix_only.whole.error, Some("no_keyframe"))
  assert_eq(prefix_only.prefix.frames, 2)
  assert_true(loss_profile([head, marker]) is Err("no_keyframe"))
  let both = loss_profile([av_header(), av_cluster(1, av_blocks())]).unwrap()
  assert_eq(both.whole.audio_packets, 3)
  assert_true(both.whole == both.prefix)
  for t in both.trials {
    assert_true(t.whole == t.prefix)
  }
}

///|
test "bounds, cumulative work and missing or damaged initialization stop profiling" {
  assert_true(loss_profile([head]) is Err("profile_needs_chunks"))
  assert_true(loss_profile([head, b"", b""]) is Err("profile_needs_chunks"))
  assert_true(
    loss_profile([head, cluster(0)], base=0x7ffffffe) is Err("invalid_range"),
  )
  assert_true(loss_profile([b"", head, cluster(0)]) is Err("missing_header"))
  assert_true(loss_profile([b"\x1a", cluster(0)]) is Err("invalid_ebml"))
  assert_true(loss_profile(Array::make(65, b"x")) is Err("profile_limit"))
  assert_true(
    loss_profile(Array::make(64, Bytes::make(65537, 0))) is Err("profile_limit"),
  )
  assert_true(
    loss_profile(Array::make(64, Bytes::make(65536, 0))) is Err("invalid_ebml"),
  )
}

///|
test "the baseline cannot bypass trusted manifest digests" {
  let m = parse_manifest(
    (
      #|{"mime":"video/webm","sequence_base":8,"expected_count":2,"directory":"chunks","pattern":"NN.bin"}
    ),
  ).unwrap()
  let digest = "a".repeat(64)
  let signed = m.with_sha256([digest, digest]).unwrap()
  let parts = [head, cluster(0)]
  assert_true(signed.loss_profile(parts) is Err("sha256_required"))
  assert_true(
    signed.loss_profile(parts, observed=Some([digest, "b".repeat(64)]))
    is Err("profile_checksum_mismatch"),
  )
  assert_true(
    signed.loss_profile(parts, observed=Some([digest, digest])).unwrap() ==
    loss_profile(parts, base=8).unwrap(),
  )
}
