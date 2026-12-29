///|
/// Simulated host digests for byte routing tests. The library does not hash.
fn backup_manifest(expected : Array[String]) -> Manifest {
  {
    mime: "video/webm",
    directory: ".",
    pattern: "NN.bin",
    sequence_base: 41,
    expected_count: expected.length(),
    sha256: Some(expected),
  }
}

///|
test "healthy slots win, repeated slots use one backup and no digest is serialized" {
  let a = "a".repeat(64)
  let b = "b".repeat(64)
  let c = "c".repeat(64)
  let m = backup_manifest([a, b, c, b.to_upper(), c])
  let plan = m
    .match_backups([a.to_upper(), "", "", a, a], ["", a, b.to_upper(), b])
    .unwrap()
  assert_eq(plan.candidates, 4)
  assert_eq(plan.used, 1)
  assert_true(
    plan.fills ==
    [
      { chunk: 42, candidate_index: 2, replaced: false, },
      { chunk: 44, candidate_index: 2, replaced: true, },
    ],
  )
  assert_true(plan.unresolved == [43, 45])
  let report = @json.to_json(plan).stringify().to_lower()
  for digest in [a, b, c] {
    assert_false(report.contains(digest))
  }
}

///|
test "all primary states and backup subsets of a split marker match direct trusted recovery" {
  let original = [
    head + cluster(0),
    marker[:2].to_owned(),
    cluster(4)[2:].to_owned(),
  ]
  let digests = ["a".repeat(64), "b".repeat(64), "c".repeat(64)]
  let other = "d".repeat(64)
  let m = backup_manifest(digests)
  // Each primary slot may be correct, missing, or a plausible but wrong
  // chunk. The wrong copy is also present among the backup candidates.
  for code in 0..<27 {
    let primary = original.copy()
    let observed = digests.copy()
    let mut states = code
    for i in 0..<3 {
      if states % 3 != 0 {
        let empty = states % 3 == 1
        primary[i] = if empty { b"" } else { cluster(8) }
        observed[i] = if empty { "" } else { other }
      }
      states = states / 3
    }
    let before = primary.copy()
    let hashes = observed.copy()
    for mask in 0..<8 {
      let files = [cluster(8)]
      let candidates = [other]
      let slots = primary.copy()
      let actual = observed.copy()
      for i in [2, 1, 0] {
        if (mask & (1 << i)) != 0 {
          files.push(original[i])
          candidates.push(digests[i])
          slots[i] = original[i]
          actual[i] = digests[i]
        }
      }
      let (repaired, plan) = m
        .recover_with_backups(primary, observed, files, candidates)
        .unwrap()
      let direct = m.recover(slots, observed=Some(actual)).unwrap()
      assert_true(repaired.report == direct.report)
      assert_true(repaired.output(0) == direct.output(0))
      assert_true(repaired.frame_at(5) == direct.frame_at(5))
      assert_true(
        plan.unresolved ==
        [0, 1, 2].filter(i => actual[i] != digests[i]).map(i => i + 41),
      )
      assert_true(
        plan.fills.map(f => f.chunk) ==
        [0, 1, 2].filter(i => observed[i] != actual[i]).map(i => i + 41),
      )
      assert_true(before == primary && hashes == observed)
    }
  }
}

///|
test "verified backups still respect truncated live cluster policy" {
  let a = "a".repeat(64)
  let m = backup_manifest([a, "b".repeat(64)])
  for prefix in [false, true] {
    let (result, plan) = m
      .recover_with_backups(
        [b"", b""],
        ["", ""],
        [head + live(0)],
        [a],
        keep_prefix=prefix,
      )
      .unwrap()
    assert_eq(result.output(0) is Some(_), prefix)
    assert_true(plan.unresolved == [42])
    assert_true(result.report.missing == [42])
  }
}

///|
test "backup matching rejects incomplete trust and malformed observations" {
  let a = "a".repeat(64)
  let expected = [a]
  let m = backup_manifest(expected)
  let plain = { ..m, sha256: None, }
  assert_true(plain.match_backups([""], [a]) is Err("sha256_required"))
  let invalid = { ..m, sequence_base: 0x7fffffff, }
  assert_true(invalid.match_backups([""], [a]) is Err("invalid_range"))
  assert_true(m.match_backups([], [a]) is Err("slot_count"))
  assert_true(
    m.match_backups([""], Array::make(65537, "")) is Err("backup_limit"),
  )
  assert_true(m.match_backups([""], Array::make(65536, "")) is Ok(_))
  for bad in ["a", "g".repeat(64)] {
    assert_true(m.match_backups([bad], [a]) is Err("invalid_observation"))
    assert_true(m.match_backups([a], [a, bad]) is Err("invalid_observation"))
  }
  expected[0] = ""
  assert_true(m.match_backups([""], [a]) is Err("invalid_sha256"))
  expected.push(a)
  assert_true(m.match_backups([""], [a]) is Err("invalid_sha256"))
}

///|
test "all byte slots and empty observations must agree even for unused files" {
  let a = "a".repeat(64)
  let m = backup_manifest([a])
  assert_true(m.recover_with_backups([], [a], [], []) is Err("slot_count"))
  assert_true(
    m.recover_with_backups([head], [a], [], [a]) is Err("backup_count"),
  )
  assert_true(m.recover_with_backups([head], [], [], []) is Err("slot_count"))
  for slot in [(head, ""), (b"", a)] {
    let (bytes, digest) = slot
    assert_true(
      m.recover_with_backups([bytes], [digest], [head], [a])
      is Err("invalid_observation"),
    )
    assert_true(
      m.recover_with_backups([head], [a], [bytes], [digest])
      is Err("invalid_observation"),
    )
  }
}

///|
test "the 256 MiB limit counts unused backups and repeated matches separately" {
  let a = "a".repeat(64)
  let block = Bytes::make(1024 * 1024, 0)
  let one = backup_manifest([a])
  assert_true(
    one.recover_with_backups(
      [head],
      [a],
      Array::make(256, block),
      Array::make(256, a),
    )
    is Err("input_too_large"),
  )
  let repeated = backup_manifest(Array::make(257, a))
  assert_true(
    repeated.recover_with_backups(
      Array::make(257, b""),
      Array::make(257, ""),
      [block],
      [a],
    )
    is Err("input_too_large"),
  )
}
