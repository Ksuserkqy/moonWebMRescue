///|
fn tagged(id : Bytes, data : Bytes) -> Bytes {
  id + Bytes::make(1, (128 + data.length()).to_byte()) + data
}

///|
fn alpha_header() -> Bytes {
  let props = entry[2:15].to_owned() +
    tagged(b"\xe0", entry[17:].to_owned() + b"\x53\xc0\x81\x01")
  ebml + info + tagged(b"\x16\x54\xae\x6b", tagged(b"\xae", props))
}

///|
fn pair(color : Bytes, plane : Bytes, reference~ : Bytes = b"") -> Bytes {
  let block = tagged(b"\xa1", replace(color, 5, 0)[2:].to_owned())
  let more = tagged(b"\xa6", b"\xee\x81\x01" + tagged(b"\xa5", plane))
  tagged(b"\xa0", block + tagged(b"\x75\xa1", more) + reference)
}

///|
test "VP8 BlockGroup requires alpha declaration and paired random access" {
  let independent = pair(key, key[6:].to_owned())
  let predicted = pair(delta, delta[6:].to_owned(), reference=b"\xfb\x81\x00")
  let good = finite(b"\xe7\x81\x00" + independent + predicted)
  let plan = recover([alpha_header() + good])
  assert_true(plan.report.video.unwrap().alpha_mode)
  assert_true(plan.report.segments[0].clusters[0].alpha)
  assert_eq(plan.report.segments[0].frames, 2)
  assert_true(recover([head + good]).output(0) is None)
  for
    invalid in [
      predicted,
      pair(key, b""),
      pair(key, delta[6:].to_owned()),
      pair(delta, key[6:].to_owned()),
      pair(replace(key, 6, 0x20), key[6:].to_owned()),
      pair(key, replace(key, 6, 0x20)[6:].to_owned()),
      pair(key, replace(key, 13, 1)[6:].to_owned()),
      independent + delta,
      key + predicted,
      independent + pair(delta, delta[6:].to_owned(), reference=b"\xfb\x81\x07"),
      pair(key, key[6:].to_owned(), reference=b"\xfb\x81\x00"),
    ] {
    let bad = alpha_header() + finite(b"\xe7\x81\x00" + invalid)
    assert_true(recover([bad]).output(0) is None)
  }
}

///|
test "BlockAdditional cannot overrun its parent or claim another ID" {
  let body = pair(key, key[6:].to_owned())
  let id = body.find(b"\xee\x81\x01").unwrap()
  let data = body.find(b"\xa5\x8c").unwrap()
  for
    invalid in [
      replace(body, id + 2, 2),
      replace(body, data + 1, 0xff),
      replace(body, data + 1, 0xfe),
      replace(body, data + 1, 0x8b),
    ] {
    assert_true(
      recover([alpha_header() + finite(b"\xe7\x81\x00" + invalid)]).output(0)
      is None,
    )
  }
  let good = alpha_header() + finite(b"\xe7\x81\x00" + body)
  for i in 0..<good.length() {
    assert_true(recover([good[:i].to_owned()]).output(0) is None)
  }
  let nested = pair(key, key[6:].to_owned() + cluster(1))
  let r = recover([alpha_header() + marker + b"\xff\xe7\x81\x00" + nested]).report
  assert_eq(r.segments[0].frames, 1)
}

///|
test "prefix salvage never separates an alpha plane or reference from its color block" {
  let a = alpha_header() + marker + b"\xff\xe7\x81\x00"
  let first = pair(key, key[6:].to_owned())
  let next = pair(delta, delta[6:].to_owned(), reference=b"\xfb\x81\x00")
  for i in 0..<first.length() {
    assert_true(
      recover([a + first[:i].to_owned(), b""], keep_prefix=true).output(0)
      is None,
    )
  }
  let expected = recover([a + first]).output(0)
  for i in 0..<next.length() {
    let plan = recover([a + first + next[:i].to_owned(), b""], keep_prefix=true)
    assert_true(plan.output(0) == expected)
    assert_true(plan.report.segments[0].clusters[0].alpha)
    assert_eq(plan.report.segments[0].frames, 1)
  }
}

///|
test "duplicate alpha planes never compete for a single color frame" {
  let block = tagged(b"\xa1", replace(key, 5, 0)[2:].to_owned())
  let plane = tagged(b"\xa5", key[6:].to_owned())
  let more = tagged(b"\xa6", b"\xee\x81\x01" + plane + plane)
  let bad = tagged(b"\xa0", block + tagged(b"\x75\xa1", more))
  let restart = finite(b"\xe7\x81\x05" + pair(key, key[6:].to_owned()))
  let plan = recover([alpha_header() + finite(b"\xe7\x81\x00" + bad) + restart])
  assert_true(plan.frame_at(0) is None)
  assert_true(plan.frame_at(5).unwrap().alpha is Some(_))
  assert_true(plan.output(0) == recover([alpha_header() + restart]).output(0))
}
