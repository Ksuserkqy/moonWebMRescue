///|
/// Replace only the EBML header. The Segment still contains a complete keyframe.
fn recording_with_header(fields : Bytes) -> Bytes {
  tagged(b"\x1a\x45\xdf\xa3", b"\x42\x82\x84webm" + fields) +
  head[12:].to_owned() +
  cluster(0)
}

///|
fn reject_header(fields : Bytes) -> Unit raise {
  let input = recording_with_header(fields)
  for keep_prefix in [false, true] {
    let plan = recover([input, b"", cluster(20)], keep_prefix~)
    assert_eq(plan.report.error, Some("invalid_ebml"))
    assert_true(plan.report.missing == [1])
    assert_true(plan.report.segments.is_empty())
    assert_true(plan.output_parts(0) is None)
    assert_true(plan.frame_at(20) is None)
  }
}

///|
test "singleton EBML fields cannot be repeated even with identical values" {
  for
    field in [
      b"\x42\x86\x81\x01", b"\x42\xf7\x81\x01", b"\x42\xf2\x81\x04", b"\x42\xf3\x81\x08",
      b"\x42\x87\x81\x02", b"\x42\x85\x81\x01",
    ] {
    reject_header(field + b"\xec\x80" + field)
  }
  reject_header(b"\x42\x82\x84webm")
}

///|
test "inconsistent or malformed version fields invalidate the whole recording" {
  for
    fields in [
      b"\x42\xf2\x81\x03", b"\x42\xf3\x81\x07", b"\x42\x85\x81\x03\x42\x87\x81\x02",
      b"\x42\x87\x81\x02\x42\x85\x81\x03", b"\x42\x85\x81\x02", b"\x42\x87\x80\x42\x85\x81\x02",
      b"\x42\x87\x81\x05\x42\x85\x81\x05", b"\x42\x86\x81\x00", b"\x42\x87\x81\x00",
      b"\x42\x85\x81\x00", b"\x42\xf7\x81\x00", b"\x42\x87\x82\x01", b"\x42\x87\x89\x01\x00\x00\x00\x00\x00\x00\x00\x01",
      b"\x42\x86\x01\xff\xff\xff\xff\xff\xff\xfe",
    ] {
    reject_header(fields)
  }
}

///|
test "version order, declared defaults and compatible newer writers preserve bytes" {
  let padding = tagged(b"\xec", b"\x42\x85\x81\x05" + marker)
  for
    fields in [
      b"",
      b"\x42\x86\x80\x42\xf7\x80\x42\xf2\x80\x42\xf3\x80\x42\x87\x80\x42\x85\x80",
      b"\x42\x85\x81\x04\x42\x87\x81\x05" + padding + padding,
      b"\x42\x87\x88\xff\xff\xff\xff\xff\xff\xff\xff\x42\x85\x81\x04",
    ] {
    let input = recording_with_header(fields)
    let expected = recover([input]).output(0)
    assert_true(expected is Some(_))
    let end = 12 + fields.length()
    assert_true(expected.unwrap()[:end] == input[:end])
    for pos in 1..<end {
      let split = recover([input[:pos].to_owned(), input[pos:].to_owned()])
      assert_true(split.output(0) == expected)
      assert_true(
        recover([input[:pos].to_owned(), b"", input[pos:].to_owned()]).output(0)
        is None,
      )
    }
  }
}
