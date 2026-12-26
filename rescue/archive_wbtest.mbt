///|
test "ZIP checksums cover exact views across boundaries" {
  let raw = b"X123456789Y"
  assert_eq(zip_crc([]), 0U)
  for cut in 1..<11 {
    assert_eq(zip_crc([raw[1:cut], raw[cut:10]]), 0xcbf43926U)
  }
}

///|
test "ZIP only includes valid outputs and the supplied report" {
  let json = b"{\"exported\":2}"
  assert_true(recover([head]).zip_parts(json) is None)
  let raw = head + cluster(0) + b"junk" + cluster(9)
  let plan = recover([raw])
  assert_true(plan.zip_parts(b"") is None)
  plan.report.segments.clear()
  let entries = plan.zip_parts(json).unwrap()
  assert_eq(entries.length(), 9)
  for i in 0..<2 {
    let start = 3 * i
    let bytes = entries[start + 1].to_owned() + entries[start + 2].to_owned()
    assert_true(entries[start].has_prefix(b"PK\x03\x04"))
    assert_true(entries[start + 2].data() == raw)
    assert_true(plan.output(i) == Some(bytes))
  }
  assert_true(entries[7].equal_to_bytes(json))
  assert_true(entries[8].has_prefix(b"PK\x01\x02"))
}
