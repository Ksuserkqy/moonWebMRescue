///|
/// Minimal structural inputs. The opaque payload here is *not* decoder evidence.
let ebml : Bytes = b"\x1a\x45\xdf\xa3\x87\x42\x82\x84webm\x18\x53\x80\x67\xff"

///|
let info : Bytes = b"\x15\x49\xa9\x66\x80"

///|
let entry : Bytes = b"\xae\x95\xd7\x81\x01\x83\x81\x01\x86\x85V_VP8\xe0\x86\xb0\x81\x01\xba\x81\x01"

///|
let head : Bytes = ebml + info + b"\x16\x54\xae\x6b\x97" + entry

///|
let marker : Bytes = b"\x1f\x43\xb6\x75"

///|
let key : Bytes = b"\xa3\x90\x81\x00\x00\x80\x30\x00\x00\x9d\x01\x2a\x01\x00\x01\x00\xaa\xbb"

///|
let delta : Bytes = b"\xa3\x89\x81\x00\x01\x00\x31\x00\x00\xaa\xbb"

///|
fn finite(data : Bytes) -> Bytes {
  marker + Bytes::from_array([(128 + data.length()).to_byte()]) + data
}

///|
fn cluster(ms : Byte) -> Bytes {
  finite(b"\xe7\x81" + Bytes::make(1, ms) + key + delta)
}

///|
fn replace(b : Bytes, pos : Int32, byte : Byte) -> Bytes {
  b[:pos].to_owned() + Bytes::make(1, byte) + b[pos + 1:].to_owned()
}

///|
test "VINT finite, reserved, truncated, and beyond signed size" {
  for w in 1..<=8 {
    let bit = 1 << (8 - w)
    let one = if w == 1 {
      b"\x81"
    } else {
      Bytes::make(1, bit.to_byte()) + Bytes::make(w - 2, 0) + b"\x01"
    }
    let unknown = Bytes::make(1, (2 * bit - 1).to_byte()) +
      Bytes::make(w - 1, 255)
    assert_eq(read_size(one, 0, w).unwrap().value, Some(1L))
    assert_true(read_size(unknown, 0, w).unwrap().value is None)
    for i in 0..<w {
      assert_true(read_size(one, 0, i) is None)
    }
  }
  let huge = b"\x01\xff\xff\xff\xff\xff\xff\xfe"
  assert_true(read_size(huge, 0, 8).unwrap().end(8) is None)
  assert_true(read_size(b"\x00", 0, 1) is None)
  assert_true(read_size(b"", -1, 0) is None)
  assert_true(read_size(b"", 0, 1) is None)
}

///|
test "all cuts of header or finite cluster fail closed, adjacent cuts recover" {
  let input = head + cluster(0)
  for i in 0..<input.length() {
    let left = input[:i].to_owned()
    let right = input[i:].to_owned()
    assert_true(recover([left]).output(0) is None)
    if i != 0 {
      let r = recover([left, right]).report
      assert_eq(r.segments[0].frames, 2)
      assert_eq(r.segments[0].source.end_offset, right.length())
    }
  }
}

///|
test "invalid EBML, scale, codec, geometry, tracks or segment bounds cannot export" {
  for
    bad in [
      b"",
      b"\x1a\x45\xdf\xa3",
      replace(head, 8, 0),
      replace(head, 16, 0x80),
      ebml + b"\x15\x49\xa9\x66\x85\x2a\xd7\xb1\x81\x01" + head[22:].to_owned(),
      ebml + info + b"\x16\x54\xae\x6b\xae" + entry + entry,
      replace(head, head.find(b"V_VP8").unwrap() + 4, 0x39),
      replace(head, head.length() - 1, 2),
    ] {
    assert_true(recover([bad + cluster(0)]).output(0) is None)
  }
  assert_true(
    recover([b"", head + cluster(0)]).report.error == Some("missing_header"),
  )
  assert_true(recover([]).report.error == Some("missing_header"))
  assert_true(recover([head], base=-1).report.error == Some("invalid_range"))
}

///|
test "invalid blocks, tag mismatch, partition, frame size or time rejected" {
  for
    bad in [
      replace(key, 2, 0x82),
      replace(key, 4, 1),
      replace(key, 5, 0x82),
      replace(key, 5, 0),
      replace(key, 6, 0x31),
      replace(key, 6, 0x10),
      replace(key, 8, 0x7f),
      replace(key, 9, 0),
      replace(key, 12, 2),
      key + replace(delta, 4, 0),
      key + replace(delta, 3, 0xff),
      key + replace(delta, 6, 0x30),
      key + b"\xa3\xfe",
      delta,
    ] {
    let p = recover([head + finite(b"\xe7\x81\x00" + bad)])
    assert_true(p.output(0) is None)
  }
  let overflow = finite(b"\xe7\x84\x7f\xff\xff\xff" + key + delta)
  assert_true(recover([head + overflow]).output(0) is None)
}

///|
test "hidden VP8 or invisible SimpleBlock never becomes a display frame" {
  for
    bad in [
      replace(key, 6, 0x20) + delta,
      key + replace(delta, 6, 0x21),
      replace(key, 5, 0x88) + delta,
      key + replace(delta, 5, 0x08),
    ] {
    let middle = finite(b"\xe7\x81\x04" + bad)
    for prefix in [false, true] {
      let plan = recover(
        [head + cluster(0) + middle + cluster(8)],
        keep_prefix=prefix,
      )
      assert_true(plan.report.segments.map(s => s.frames) == [2, 2])
      assert_true(plan.frame_at(4) is None)
      assert_true(plan.frame_at(5) is None)
      assert_eq(plan.frame_at(8).unwrap().segment_index, 1)
      assert_eq(
        plan.report.gaps[0].discarded[0].reason,
        "unsupported_invisible",
      )
      let tail = head + marker + b"\xff\xe7\x81\x00" + bad + b"\xa3"
      assert_true(recover([tail], keep_prefix=prefix).output(0) is None)
    }
  }
  // The discardable bit alone does not hide a picture.
  let ok = head + finite(b"\xe7\x81\x00" + key + replace(delta, 5, 1))
  assert_eq(recover([ok]).report.segments[0].frames, 2)
}

///|
test "split within one file, no damaged leading bytes promoted to header" {
  let bad = finite(b"\xe7\x81\x02" + delta)
  let p = recover([head + cluster(0) + bad + cluster(4)])
  assert_eq(p.report.segments.length(), 2)
  assert_eq(p.report.gaps[0].start_ms, Some(2))
  assert_eq(p.report.gaps[0].resume_ms, Some(4))
  let leading = recover([head + bad + cluster(4)])
  assert_true(leading.output(0) == p.output(1))
  assert_true(leading.output(0).unwrap().find(bad) is None)
  let back = recover([head + cluster(2) + cluster(1) + cluster(4)])
  assert_eq(back.report.gaps[0].discarded[0].reason, "invalid_timestamp")
  assert_eq(back.report.segments.length(), 2)
}

///|
test "never scan into bounded rejected clusters or metadata for a plausible nested cluster" {
  let nested = cluster(1)
  let bad = finite(b"\xe7\x81\x00" + nested)
  let padding = b"\xec" +
    Bytes::make(1, (128 + nested.length()).to_byte()) +
    nested
  let r = recover([head + bad + padding + cluster(4)]).report
  assert_eq(r.segments.length(), 1)
  assert_eq(r.segments[0].start_ms, 4)
  for suffix in [b"\xff", b"\x81\xe7", b"\x83\xe7\x81\x00", b"\x89\xe7\x81\x00"] {
    assert_true(recover([head + marker + suffix]).output(0) is None)
  }
}

///|
test "arbitrary runs leave missing time unknown and false candidates do not stall" {
  let p = recover([
    head + cluster(0),
    b"",
    b"",
    marker + b"\x00" + marker + b"\xfe" + cluster(5),
    b"",
  ])
  assert_eq(p.report.segments.length(), 2)
  assert_eq(p.report.gaps.length(), 2)
  assert_true(p.report.gaps[0].missing == [1, 2])
  assert_true(p.report.gaps[0].start_ms is None)
  assert_eq(p.report.gaps[0].resume_ms, Some(5))
  assert_true(p.report.gaps[1].resume_ms is None)
}

///|
fn live(ms : Byte) -> Bytes {
  marker +
  b"\x01\xff\xff\xff\xff\xff\xff\xff\xe7\x81" +
  Bytes::make(1, ms) +
  key +
  delta
}

///|
test "unknown Cluster ends at the next sibling or exact input EOF, never a gap" {
  let p = recover([head + live(1) + live(4), b"", live(10)])
  let r = p.report
  assert_eq(r.segments.length(), 2)
  assert_eq(r.segments[0].frames, 2)
  assert_eq(r.segments[0].clusters[0].boundary, "next_cluster")
  assert_eq(r.gaps[0].discarded[0].reason, "unconfirmed_end")
  assert_eq(r.gaps[0].start_ms, Some(4))
  assert_eq(r.gaps[0].resume_ms, Some(10))
  assert_eq(r.segments[1].clusters[0].boundary, "eof")
  assert_true(recover([head + live(0), b""]).output(0) is None)
  let one = recover([head + marker + b"\xff\xe7\x81\x00" + key])
  assert_eq(one.report.segments[0].frames, 1)
}

///|
test "truncated child in a live Cluster rejects that Cluster, never trims its tail" {
  for i in 1..<delta.length() {
    let b = head + live(1) + live(4) + delta[:i].to_owned()
    let r = recover([b]).report
    assert_eq(r.segments[0].frames, 2)
    assert_eq(r.gaps[0].discarded[0].reason, "truncated_live_cluster")
    assert_true(r.gaps[0].resume_ms is None)
  }
  let oversized = b"\xa3\x01\xff\xff\xff\xff\xff\xff\xfe"
  assert_true(recover([head + live(0) + oversized]).output(0) is None)
}

///|
test "a nested marker in an opaque VP8 payload is not a live boundary" {
  let inner = cluster(2)
  let outer = replace(key, 1, (144 + inner.length()).to_byte()) + inner
  let data = head + marker + b"\xff\xe7\x81\x00" + outer + live(5)
  let r = recover([data]).report
  assert_eq(r.segments.length(), 1)
  assert_eq(r.segments[0].frames, 3)
  assert_true(r.segments[0].clusters.map(c => c.start_ms) == [0, 5])
  assert_true(r.gaps.is_empty())
}

///|
test "opt-in prefixes end at a verified block and round-trip without discarded bytes" {
  let first = head + marker + b"\xff\xe7\x81\x00" + key
  let expected = recover([first]).output(0)
  for i in 0..<delta.length() {
    let left = first + delta[:i].to_owned()
    let chunks = [left, b"", live(6)]
    assert_eq(recover(chunks).report.segments[0].start_ms, 6)
    let plan = recover(chunks, keep_prefix=true)
    let r = plan.report
    assert_true(r.keep_prefix)
    assert_true(r.segments.map(s => s.frames) == [1, 2])
    assert_eq(r.segments[0].clusters[0].boundary, "prefix")
    assert_eq(r.segments[0].source.end_offset, first.length())
    assert_true(r.gaps[0].missing == [1])
    assert_true(r.gaps[0].start_ms is None)
    assert_eq(r.gaps[0].resume_ms, Some(6))
    assert_true(plan.output(0) == expected)
    if i > 0 {
      let tail = r.gaps[0].discarded[0]
      assert_eq(tail.reason, "incomplete_tail")
      assert_eq(tail.source.bytes, i)
      let eof = recover([left], keep_prefix=true)
      assert_true(eof.output(0) == expected)
      assert_eq(eof.report.segments[0].clusters[0].boundary, "prefix")
      assert_eq(recover([eof.output(0).unwrap()]).report.segments[0].frames, 1)
    } else {
      assert_true(r.gaps[0].discarded.is_empty())
    }
  }
  for
    tail in [
      b"\xa3\x40",
      b"\x1f",
      b"\x1f\x43",
      b"\x1f\x43\xb6",
      b"\xa3\xfe" + cluster(4),
    ] {
    let p = recover([first + tail], keep_prefix=true)
    assert_true(p.output(0) == expected)
    assert_true(p.output(1) is None)
  }
}

///|
test "prefix policy never rescues finite, unanchored, or malformed input" {
  let first = head + marker + b"\xff\xe7\x81\x00"
  for i in 0..<key.length() {
    assert_true(
      recover([first + key[:i].to_owned(), b""], keep_prefix=true).output(0)
      is None,
    )
  }
  let c = cluster(0)
  for i in 0..<c.length() {
    assert_true(
      recover([head + c[:i].to_owned(), b""], keep_prefix=true).output(0)
      is None,
    )
  }
  for
    tail in [
      b"\xa3\x00",
      b"\xa3\x01\xff",
      b"\xa3\xff",
      b"\xa3\x01\xff\xff\xff\xff\xff\xff\xfe",
      b"\x00",
      b"\xec\x81\x00",
      replace(delta, 2, 0x82),
      replace(delta, 4, 0),
      replace(delta, 5, 2),
    ] {
    assert_true(
      recover([first + key + tail, b""], keep_prefix=true).output(0) is None,
    )
  }
  assert_true(recover([first + delta, b""], keep_prefix=true).output(0) is None)
  assert_true(
    recover([head + b"\x00" + live(2), b""], keep_prefix=true).output(0) is None,
  )
  let p = recover([head + cluster(0), b"", live(4) + b"\xa3"], keep_prefix=true)
  assert_eq(p.report.segments.length(), 1)
  assert_eq(p.report.segments[0].last_ms, 1)
}
