///|
test "filenames describe observations, original endpoints require confirmation" {
  let info = @rescue.inspect_filenames([
    "cam-102.part", "cam-098.part", "cam-099.part", "readme.txt", ".DS_Store",
  ]).unwrap()
  assert_eq(info.files, 3)
  assert_eq(info.lowest, 98)
  assert_eq(info.highest, 102)
  assert_eq(info.pattern, "cam-NNN.part")
  let m = info.manifest(96, 103).unwrap()
  assert_eq(m.sequence_base, 96)
  assert_eq(m.expected_count, 8)
  assert_eq(m.filename(0), Some("cam-096.part"))
  assert_eq(m.filename(7), Some("cam-103.part"))
  assert_true(m.sha256 is None)
  assert_true(@rescue.parse_manifest(@json.to_json(m).stringify()) is Ok(_))
  for bounds in [(-1, 102), (99, 102), (98, 101), (0, 65536), (5, 1)] {
    let (a, b) = bounds
    assert_true(info.manifest(a, b) is Err("invalid_range"))
  }
}

///|
test "reject ambiguous or noncanonical names, including aliases and paths" {
  for
    bad in [
      ["01.bin", "1.bin"],
      ["1.bin", "002.bin"],
      ["00.bin", "00.bin"],
      ["000.bin", "01.bin"],
      ["a1.bin", "b2.bin"],
      ["1.bin", "2.part"],
      ["1.bin", "2.BIN"],
      ["1.bin", "notes.bin"],
      ["N-1.bin", "N-2.bin"],
      ["1.bin", "../2.bin"],
      ["00000000000.bin", "00000000001.bin"],
    ] {
    assert_true(@rescue.inspect_filenames(bad) is Err("ambiguous_series"))
  }
  for names in [[], ["1.bin"], ["foo.webm", "1.webm", "2.webm"]] {
    assert_true(@rescue.inspect_filenames(names) is Err("missing_manifest"))
  }
  for f in ["capture.json", "Capture.JSON"] {
    assert_true(
      @rescue.inspect_filenames(["0.bin", "1.bin", f])
      is Err("manifest_present"),
    )
  }
}

///|
test "limit numeric range before allocating the observed slots" {
  for
    names in [
      ["0.bin", "65536.bin"],
      ["0.bin", "2147483647.bin"],
      ["0000000001.bin", "9000000000.bin"],
    ] {
    assert_true(@rescue.inspect_filenames(names) is Err("invalid_range"))
  }
  let edge = @rescue.inspect_filenames(["2147483645.bin", "2147483646.bin"]).unwrap()
  assert_true(edge.manifest(2147483645, 2147483647) is Err("invalid_range"))
  let m = edge.manifest(2147483645, 2147483646).unwrap()
  assert_eq(m.filename(1), Some("2147483646.bin"))
  let plain = @rescue.inspect_filenames(["100.bin", "9.bin", "10.bin"]).unwrap()
  assert_eq(plain.pattern, "N.bin")
  assert_eq(plain.manifest(0, 65535).unwrap().expected_count, 65536)
}

///|
test "numbered chunks reject ambiguous input before parsing any bytes" {
  for bounds in [(-1, 1), (7, 6), (0, 65536), (0x7fffffff, 0x7fffffff)] {
    let (first, last) = bounds
    assert_true(
      @rescue.recover_numbered([], first~, last~) is Err("invalid_range"),
    )
  }
  for number in [-2147483648, 9, 13, 0x7fffffff] {
    assert_true(
      @rescue.recover_numbered([(number, b"x")], first=10, last=12)
      is Err("chunk_out_of_range"),
    )
  }
  for first_copy in [b"", b"x"] {
    for second_copy in [b"", b"x", b"y"] {
      assert_true(
        @rescue.recover_numbered(
          [(11, first_copy), (10, b"bad"), (11, second_copy)],
          first=10,
          last=12,
        )
        is Err("duplicate_chunk"),
      )
    }
  }
}

///|
test "preserve missing endpoints, empty files and the full legal range" {
  let plan = @rescue.recover_numbered(
    [(12, b""), (11, b"data")],
    first=10,
    last=13,
  ).unwrap()
  assert_true(plan.report.missing == [10, 12, 13])
  assert_eq(plan.report.error, Some("missing_header"))
  assert_true(plan.output(0) is None)
  let empty = @rescue.recover_numbered([], first=1, last=65536).unwrap()
  assert_eq(empty.report.missing.length(), 65536)
  assert_eq(empty.report.missing[0], 1)
  assert_eq(empty.report.missing[65535], 65536)
  let single = @rescue.recover_numbered(
    [(0x7ffffffe, b"")],
    first=0x7ffffffe,
    last=0x7ffffffe,
  ).unwrap()
  assert_true(single.report.missing == [0x7ffffffe])
}
