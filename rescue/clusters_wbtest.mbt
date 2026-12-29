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

///|
fn predicted_cluster(ms : Byte) -> Bytes {
  finite(b"\xe7\x81" + Bytes::make(1, ms) + replace(delta, 4, 0) + delta)
}

///|
test "an uninterrupted VP8 chain can continue across Cluster and file boundaries" {
  let first = head + cluster(0)
  let second = predicted_cluster(4)
  let chain = second + predicted_cluster(6) + cluster(8)
  for i in 0..<chain.length() {
    let chunks = [first + chain[:i].to_owned(), chain[i:].to_owned()]
    let plan = recover(chunks)
    assert_true(plan.report.gaps.is_empty())
    assert_eq(plan.report.segments.length(), 1)
    let segment = plan.report.segments[0]
    assert_eq(segment.frames, 8)
    assert_true(
      segment.clusters.map(c => c.starts_with_keyframe) ==
      [true, false, false, true],
    )
    assert_true(
      plan.packets(0).unwrap().map(p => p.pts_ms).to_array() ==
      [0, 1, 4, 5, 6, 7, 8, 9],
    )
    let found = plan.frame_at(6).unwrap()
    assert_false(found.key)
    assert_true(replay(chunks, found.source) == delta[6:].to_owned())
    check_plan(chunks)
  }
}

///|
test "continuation requires adjacent accepted SimpleBlocks and cannot restart a segment" {
  let left = head + cluster(0)
  let right = predicted_cluster(6) + cluster(8)
  // A previous timestamp alone is not evidence of uninterrupted decoding.
  for
    chunks in [
      [left, b"", right],
      [left + b"\x00" + right],
      [left + b"\xec\x80" + right],
      [left + finite(b"\xe7\x81\x03" + replace(key, 2, 0x82)) + right],
      [left + predicted_cluster(1) + right],
      [left + finite(b"\xe7\x81\x03" + delta) + right],
      [
        left +
        finite(b"\xe7\x81\x03" + replace(delta, 4, 0) + b"\xa3\xfe") +
        right,
      ],
    ] {
    let plan = recover(chunks, keep_prefix=true)
    assert_true(plan.report.segments.map(s => s.start_ms) == [0, 8])
    assert_true(plan.frame_at(6) is None)
    assert_eq(plan.report.gaps[0].resume_ms, Some(8))
    check_plan(chunks)
  }
  assert_true(recover([head + predicted_cluster(0)]).output(0) is None)
  let paired = finite(b"\xe7\x81\x00" + pair(key, key[6:].to_owned()))
  let mixed = recover([alpha_header() + paired + right])
  assert_true(mixed.frame_at(6) is None)
}

///|
test "predicted live continuations respect opaque payloads, cuts, and overflowing sizes" {
  let start = head + live(0)
  let lead = marker + b"\xff\xe7\x81\x03"
  let nested = cluster(4)
  let block = replace(
      replace(delta, 4, 0),
      1,
      (137 + nested.length()).to_byte(),
    ) +
    nested
  let bytes = start + lead + block
  let intact = recover([bytes + live(8)])
  assert_true(
    intact.report.segments[0].clusters.map(c => c.start_ms) == [0, 3, 8],
  )
  assert_eq(intact.report.segments[0].frames, 5)
  for i in 1..<block.length() {
    let plan = recover(
      [start + lead + block[:i].to_owned(), b"", live(8)],
      keep_prefix=true,
    )
    assert_true(plan.report.segments.map(s => s.frames) == [2, 2])
  }
  let cut = [bytes + b"\xa3\x40", b"", live(8)]
  assert_true(recover(cut).report.segments.map(s => s.frames) == [2, 2])
  let saved = recover(cut, keep_prefix=true)
  assert_true(saved.report.segments.map(s => s.frames) == [3, 2])
  assert_eq(saved.report.segments[0].clusters[1].boundary, "prefix")
  assert_true(saved.output(0) == recover([bytes]).output(0))
  let huge = b"\xa3\x01\xff\xff\xff\xff\xff\xff\xfe"
  let bad = recover([bytes + huge], keep_prefix=true)
  assert_eq(bad.report.segments[0].frames, 2)
}

///|
test "metadata ends a live cluster and clears prediction without promoting embedded video" {
  for id in [b"\x1c\x53\xbb\x6b", b"\x12\x54\xc3\x67", b"\x11\x4d\x9b\x74"] {
    let tag = tagged(id, cluster(4))
    let bytes = head + live(0) + tag + predicted_cluster(8) + cluster(12)
    for keep_prefix in [false, true] {
      let plan = recover([bytes], keep_prefix~)
      let segments = plan.report.segments
      assert_true(segments.map(s => s.start_ms) == [0, 12])
      assert_eq(segments[0].clusters[0].boundary, "metadata")
      assert_true(plan.frame_at(4) is None && plan.frame_at(8) is None)
      assert_true(plan.output(0) == recover([head + live(0)]).output(0))
      assert_true(plan.output(1) == recover([head + cluster(12)]).output(0))
    }
  }
}

///|
test "anchored metadata owns even a torn payload with a plausible Cluster inside" {
  let first = head + cluster(0)
  let expected = recover([first]).output(0)
  let inner = cluster(4)
  for
    id in [
      b"\x1c\x53\xbb\x6b", b"\x12\x54\xc3\x67", b"\x11\x4d\x9b\x74", b"\xec",
    ] {
    for
      (suffix, reason) in [
        (b"\xfe" + inner, "truncated_metadata"),
        (b"", "truncated_metadata"),
        (b"\x40", "truncated_metadata"),
        (b"\x01\xff\xff\xff\xff\xff\xff\xfe" + inner, "truncated_metadata"),
        (b"\x00" + inner, "invalid_metadata_size"),
        (b"\xff" + inner, "invalid_metadata_size"),
      ] {
      let tail = id + suffix
      let chunks = [first + tail, b"", cluster(8)]
      let plan = recover(chunks)
      assert_eq(plan.report.segments.map(s => s.start_ms), [0, 8])
      assert_true(plan.output(0) == expected && plan.frame_at(4) is None)
      let gap = plan.report.gaps[0]
      assert_true(gap.missing == [1] && gap.start_ms is None)
      assert_eq(gap.resume_ms, Some(8))
      assert_eq(gap.discarded.length(), 1)
      assert_eq(gap.discarded[0].reason, reason)
      assert_true(replay(chunks, gap.discarded[0].source) == tail)
    }
    // A marker in arbitrary bytes after a gap cannot claim the whole run.
    let unanchored = recover([first, b"", id + b"\xfe" + inner])
    assert_true(unanchored.report.segments.map(s => s.start_ms) == [0, 4])
  }
}

///|
test "a torn Segment index still terminates an anchored live Cluster" {
  let first = head + live(0)
  let expected = recover([first]).output(0)
  for id in [b"\x1c\x53\xbb\x6b", b"\x12\x54\xc3\x67", b"\x11\x4d\x9b\x74"] {
    let body = cluster(4) + b"\x00"
    let tag = id + b"\x40" + Bytes::make(1, body.length().to_byte()) + body
    for i in id.length()..<tag.length() {
      let cut = tag[:i].to_owned()
      for keep_prefix in [false, true] {
        let plan = recover([first + cut], keep_prefix~)
        assert_true(plan.output(0) == expected && plan.output(1) is None)
        assert_eq(plan.report.segments[0].clusters[0].boundary, "metadata")
        let d = plan.report.gaps[0].discarded[0]
        assert_eq(d.reason, "truncated_metadata")
        assert_eq(d.source.bytes, cut.length())
      }
    }
    // Adjacent chunks can divide the ID, the VINT, or the opaque payload.
    for i in 1..<tag.length() {
      let chunks = [first + tag[:i].to_owned(), tag[i:].to_owned() + cluster(8)]
      let plan = recover(chunks)
      assert_true(plan.report.gaps.is_empty())
      assert_true(plan.report.segments.map(s => s.start_ms) == [0, 8])
    }
    for i in 1..<id.length() {
      assert_true(recover([first + id[:i].to_owned()]).output(0) is None)
    }
    let untrusted = [head + cluster(0), b"", live(4) + id + b"\xfe"]
    assert_true(recover(untrusted, keep_prefix=true).output(1) is None)
    // An identical torn index inside the coded frame is opaque data.
    let embedded = id + b"\xfe" + body
    let block = replace(key, 1, (144 + embedded.length()).to_byte()) + embedded
    let valid = head + marker + b"\xff\xe7\x81\x00" + block + live(8)
    let intact = recover([valid])
    assert_true(intact.report.gaps.is_empty())
    assert_eq(intact.report.segments[0].frames, 3)
    assert_true(intact.frame_at(8).unwrap().key)
  }
  // Void is global and can occur inside a Cluster.
  assert_true(recover([first + b"\xec\xfe"]).output(0) is None)
}

///|
test "read version and unique track declarations guard every output" {
  let ebml_with_version = tagged(
    b"\x1a\x45\xdf\xa3", b"\x42\x82\x84webm\x42\xf7\x81\x01",
  )
  let valid = ebml_with_version + head[12:].to_owned() + cluster(0)
  assert_true(recover([valid]).output(0) is Some(_))
  let tracks = tagged(b"\x16\x54\xae\x6b", entry)
  let duplicate = tagged(b"\xae", entry[2:].to_owned() + entry[15:].to_owned())
  for
    example in [
      (replace(valid, ebml_with_version.length() - 1, 2), "invalid_ebml"),
      (head + tracks + cluster(0), "duplicate_tracks"),
      (
        ebml + info + tagged(b"\x16\x54\xae\x6b", duplicate) + cluster(0),
        "unsupported_tracks",
      ),
    ] {
    let (bytes, error) = example
    let plan = recover([bytes])
    assert_eq(plan.report.error, Some(error))
    assert_true(plan.output(0) is None)
  }
}
