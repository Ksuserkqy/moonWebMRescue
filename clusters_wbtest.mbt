///|
test "missing part drops incomplete cluster only" {
  let (runs, missing) = parts()
  assert_true(missing == [2] && runs.length() == 2)
  assert_true(groups(runs[0]).map(g => g.ms) == [0, 1000])
  assert_true(groups(runs[1]).map(g => g.ms) == [3000, 4000])
  for b in runs {
    for g in groups(b) {
      assert_eq(g.frames, 5)
    }
  }
}

///|
test "split marker across files and false marker" {
  assert_eq(groups(read_chunk(3)).length(), 0)
  assert_eq(groups(read_chunk(4)).length(), 1)
  assert_eq(groups(read_chunk(3) + read_chunk(4)).length(), 2)
  assert_eq(groups(b"\x1f\x43\xb6\x75\x81\xe7").length(), 0)
}

///|
test "reject a payload that only looks like an EBML cluster" {
  assert_true(groups(b"\x1f\x43\xb6\x75\xff").is_empty())
  assert_true(groups(b"\x1f\x43\xb6\x75\x83\xe7\x81\x00").is_empty())
  assert_true(groups(b"\x1f\x43\xb6\x75\x89\xe7\x81\x00").is_empty())
}
