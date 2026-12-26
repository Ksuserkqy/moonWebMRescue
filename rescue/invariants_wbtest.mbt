///|
/// Replay the public provenance, without using the engine's internal run offsets.
fn replay(chunks : Array[Bytes], span : Source) -> Bytes raise {
  let out = @buffer.Buffer()
  assert_true(span.first_chunk >= 0 && span.last_chunk < chunks.length())
  for i in span.first_chunk..<=span.last_chunk {
    let b = chunks[i]
    let start = if i == span.first_chunk { span.first_offset } else { 0 }
    let end = if i == span.last_chunk { span.end_offset } else { b.length() }
    assert_true(0 <= start && start < end && end <= b.length())
    out.write_bytesview(b[start:end])
  }
  assert_eq(out.length(), span.bytes)
  out.to_bytes()
}

///|
fn check_plan(chunks : Array[Bytes]) -> Unit raise {
  let plan = recover(chunks)
  let r = plan.report
  assert_eq(r.segments.is_empty(), r.error is Some(_))
  assert_true(plan.output(r.segments.length()) is None)
  let mut previous = -1
  for index, s in r.segments {
    let media = replay(chunks, s.source)
    let output = plan.output(index).unwrap()
    let parts = plan.output_parts(index).unwrap()
    assert_true(parts.media.equal_to_bytes(media))
    assert_true(output[:].has_prefix(parts.header))
    assert_eq(output.length(), parts.header.length() + parts.media.length())
    assert_true(output[:].has_suffix(media[:]))
    let bytes = @buffer.Buffer()
    let mut count = 0
    for c in s.clusters {
      assert_true(c.start_ms > previous && c.last_ms >= c.start_ms)
      assert_true(c.frames > 0)
      previous = c.last_ms
      count += c.frames
      bytes.write_bytesview(replay(chunks, c.source)[:])
    }
    assert_eq(count, s.frames)
    assert_true(bytes.to_bytes() == media)
    for packet in plan.packets(index).unwrap() {
      assert_true(packet.payload.equal_to_bytes(replay(chunks, packet.source)))
      if packet.stream == VP8 {
        let frame = plan.frame_at(packet.pts_ms).unwrap()
        assert_eq(frame.segment_index, index)
        assert_true(frame.source == packet.source)
      }
    }
    let second = recover([output])
    assert_eq(second.report.segments.length(), 1)
    assert_true(second.output(0) == Some(output))
  }
  for gap in r.gaps {
    for d in gap.discarded {
      ignore(replay(chunks, d.source))
    }
    if gap.start_ms is Some(t) && gap.resume_ms is Some(t2) {
      assert_true(t < t2)
    }
  }
}

///|
test "every single-bit mutation preserves isolation and source replay" {
  for
    input in [
      head + cluster(0) + cluster(4),
      head + live(0) + live(4),
      alpha_header() + finite(b"\xe7\x81\x00" + pair(key, key[6:].to_owned())),
    ] {
    for pos in 0..<input.length() {
      for bit in 0..<8 {
        let data = replace(
          input,
          pos,
          (input[pos].to_int() ^ (1 << bit)).to_byte(),
        )
        check_plan([data])
      }
    }
  }
}

///|
test "every contiguous deletion in three finite clusters with retained gap" {
  let input = head + cluster(0) + cluster(4) + cluster(8)
  for left in head.length()..<input.length() {
    for right in (left + 1)..<=input.length() {
      let chunks = [input[:left].to_owned(), b"", input[right:].to_owned()]
      check_plan(chunks)
      let want = []
      for i in 0..<3 {
        let start = head.length() + i * cluster(0).length()
        if start + cluster(0).length() <= left || start >= right {
          want.push(i * 4)
        }
      }
      let found = []
      for s in recover(chunks).report.segments {
        for c in s.clusters {
          found.push(c.start_ms)
        }
      }
      assert_true(
        found == want,
        msg="missing byte interval [\{left}, \{right})",
      )
    }
  }
}

///|
test "all chunk sizes retain the same bytes including split header and markers" {
  let input = head + cluster(0) + live(4) + cluster(8)
  let original = recover([input]).output(0)
  for step in 1..<=input.length() {
    let chunks = []
    let mut i = 0
    while i < input.length() {
      let j = (i + step).min(input.length())
      chunks.push(input[i:j].to_owned())
      i = j
    }
    check_plan(chunks)
    assert_true(recover(chunks).output(0) == original)
  }
}

///|
test "isolate mismatches before parsing without reporting them as missing" {
  let a = "a".repeat(64)
  let b = "b".repeat(64)
  let manifest = parse_manifest(
      "{\"mime\":\"video/webm\",\"sequence_base\":41,\"expected_count\":4,\"directory\":\".\",\"pattern\":\"N\"}",
    )
    .unwrap()
    .with_sha256([a, a, a, a])
    .unwrap()
  let slots = [head + cluster(0), cluster(5), b"", cluster(9)]
  let actual = [a.to_upper(), b, "", a]
  let plan = manifest.recover(slots, observed=Some(actual)).unwrap()
  let r = plan.report
  assert_eq(r.integrity.unwrap().checked, 3)
  assert_true(r.missing == [43] && r.integrity.unwrap().mismatched == [42])
  assert_true(r.gaps[0].missing == [43] && r.gaps[0].mismatched == [42])
  assert_true(r.segments.map(s => s.start_ms) == [0, 9])
  assert_true(slots[1] == cluster(5))
  let hole = recover([slots[0], b"", b"", slots[3]])
  for i in 0..<2 {
    assert_true(plan.output(i) == hole.output(i))
  }
  actual[0] = b
  let blocked = manifest
    .recover(slots, observed=Some(actual), keep_prefix=true)
    .unwrap()
  assert_true(blocked.report.error == Some("header_mismatch"))
  assert_true(blocked.output(0) is None)
  actual[1] = "x"
  assert_true(
    manifest.recover(slots, observed=Some(actual)) is Err("invalid_observation"),
  )
}

///|
test "borrow only validated output ranges, independent of report edits" {
  let left = cluster(0)
  let right = cluster(9)
  let raw = head + left + b"\x00\xff" + right + b"\x00"
  let plan = recover([raw])
  assert_eq(plan.report.segments.length(), 2)
  plan.report.segments.clear()
  assert_true(plan.output_parts(-1) is None && plan.output_parts(2) is None)
  for i, bytes in [left, right] {
    let parts = plan.output_parts(i).unwrap()
    assert_true(parts.media.data() == raw)
    assert_true(parts.media.equal_to_bytes(bytes))
    assert_true(plan.output(i) == Some(parts.header.to_owned() + bytes))
  }
}

///|
test "a run of 65536 single-byte chunks preserves every byte and offset" {
  let input = Bytes::makei(65536, i => ((131 * i + (i >> 8)) & 255).to_byte())
  let chunks = Array::makei(input.length(), i => Bytes::make(1, input[i]))
  let run = join_run(chunks, 0, 41)
  assert_true(run.data == input)
  for i in 0..<input.length() {
    let (slot, offset) = run.locate(i)
    assert_true(slot == 41 + i && offset == 0)
  }
}

///|
test "uneven runs at a nonzero base restart on either side of each gap" {
  let chunks = [head[:1].to_owned(), head[1:].to_owned()]
  let media = [cluster(0), cluster(9), cluster(17)]
  for i, bytes in media {
    if i != 0 {
      chunks.push(b"")
    }
    // Split the marker and the last byte of the final video payload.
    let last = bytes.length() - 1
    chunks.push(bytes[:i + 1].to_owned())
    chunks.push(bytes[i + 1:last].to_owned())
    chunks.push(bytes[last:].to_owned())
  }
  let plan = recover(chunks, base=41)
  assert_true(plan.report.missing == [46, 50])
  assert_eq(plan.report.segments.length(), 3)
  for i, bytes in media {
    let segment = plan.report.segments[i]
    assert_eq(segment.source.first_chunk, 43 + 4 * i)
    assert_eq(segment.source.last_chunk, 45 + 4 * i)
    assert_eq(segment.source.end_offset, 1)
    assert_true(plan.output_parts(i).unwrap().media.equal_to_bytes(bytes))
    let packet = plan.frame_at(segment.last_ms).unwrap()
    assert_eq(packet.source.last_chunk, segment.source.last_chunk)
    assert_eq(packet.source.end_offset, 1)
  }
  check_plan(chunks)
}
