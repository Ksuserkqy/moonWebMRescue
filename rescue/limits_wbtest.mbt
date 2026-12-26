///|
fn copies(n : Int32, item : Bytes) -> Bytes {
  let b = @buffer.Buffer(capacity=n * item.length())
  for _ in 0..<n {
    b.write_bytesview(item[:])
  }
  b.to_bytes()
}

///|
fn limited(chunks : Array[Bytes], reason : String) -> Unit raise {
  let plan = recover(chunks)
  assert_eq(plan.report.error, Some(reason))
  assert_true(plan.output(0) is None)
  assert_true(plan.report.segments.is_empty() && plan.report.gaps.is_empty())
}

///|
test "budget covers overlapping candidates even across a gap" {
  // All eight outer Void elements end at the same body. An untrusted
  // marker must not be allowed to charge for this whole tail repeatedly.
  let mut nested = b""
  for _ in 0..<8 {
    nested = marker + b"\xff" + tagged(b"\xec", nested)
  }
  let chunks = [head + cluster(0), b"", nested + copies(2048, b"\xec\x80")]
  limited(chunks, "scan_limit")
  assert_true(recover(chunks).report.missing == [1])
}

///|
test "invalid markers and metadata cannot exhaust the report or return partial success" {
  let false_id = marker + b"\x00"
  let good = head + cluster(0)
  assert_eq(
    recover([good + copies(2048, false_id)]).report.segments.length(),
    1,
  )
  limited([good + copies(2049, false_id)], "report_limit")
  limited([good + copies(32768, b"\xec\x80")], "report_limit")
  limited([head + copies(4096, b"\xec\x80") + cluster(1)], "header_limit")
  let large = b"\x1a\x45\xdf\xa3\x30\x00\x00" + Bytes::make(1048576, 0)
  limited([large + good], "header_limit")
}

///|
test "bound output count and repeated initialization bytes before materialization" {
  let data = @buffer.Buffer()
  for ms in 0..<1024 {
    let time = Bytes::from_array([(ms >> 8).to_byte(), (ms & 255).to_byte()])
    let item = finite(b"\xe7\x82" + time + key) + b"\xec\x80"
    data.write_bytesview(item[:])
  }
  let media = data.to_bytes()
  let largest = recover([head + media])
  assert_eq(largest.report.segments.length(), 1024)
  let archive = largest.zip_parts(b"{}").unwrap()
  assert_eq(archive.length(), 3 * 1024 + 3)
  let directory = archive[archive.length() - 1]
  assert_true(directory.length() > 65535)
  assert_true(directory[directory.length() - 22:].has_prefix(b"PK\x05\x06"))
  limited([head + media + finite(b"\xe7\x82\x04\x00" + key)], "output_limit")
  let padded = b"\x1a\x45\xdf\xa3\x21\x00\x0b\x42\x82\x84webm\xec\x21\x00\x00" +
    Bytes::make(65536, 0) +
    head[12:].to_owned()
  limited([padded + media], "output_limit")
}

///|
test "repeated references still charge every input slot against the byte limit" {
  let block = Bytes::make(1024 * 1024, 0)
  // Reuse the same one-MiB block. The 257th slot must fail before joining.
  let slots = Array::make(257, block)
  assert_eq(recover(slots).report.error, Some("input_too_large"))
  let manifest : Manifest = {
    mime: "video/webm",
    directory: ".",
    pattern: "N.bin",
    sequence_base: 0,
    expected_count: 257,
    sha256: None,
  }
  let hashes = Array::make(257, "0".repeat(64))
  let trusted = manifest.with_sha256(hashes).unwrap()
  assert_true(
    trusted.recover(slots, observed=Some(hashes)) is Err("input_too_large"),
  )
}
