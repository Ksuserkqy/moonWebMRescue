///|
let capture : String =
  #|{"mime":"video/webm; codecs=VP8","sequence_base":98,"expected_count":3,"directory":"parts","pattern":"clip-NN.bin"}

///|
test "numbering uses manifest base and minimum padding" {
  let m = @rescue.parse_manifest(capture).unwrap()
  assert_eq(m.filename(0), Some("clip-98.bin"))
  assert_eq(m.filename(2), Some("clip-100.bin"))
  assert_true(m.filename(-1) is None && m.filename(3) is None)
}

///|
test "unsafe, malformed or ambiguous manifest" {
  for
    invalid in [
      "",
      "{}",
      capture.replace(old="98", new="98.5"),
      capture.replace(old="98", new="-2"),
      capture.replace(old="98", new="2147483646"),
      capture.replace(old=":3", new=":65537"),
      capture.replace(old=":3", new=":0"),
      capture.replace(old=":3", new=":3,\"expected_count\":4"),
      capture.replace(old="parts", new=".."),
      capture.replace(old="parts", new="/temp"),
      capture.replace(old="NN", new="N-N"),
      capture.replace(old="NN", new="/N"),
      capture.replace(old="NN", new="00"),
      capture.replace(old="VP8", new="vp9,opus"),
    ] {
    assert_true(@rescue.parse_manifest(invalid) is Err(_))
  }
}

///|
test "checksum manifest rejects null, invalid width, non-hex and wrong slot count" {
  let m = @rescue.parse_manifest(capture).unwrap()
  let a = "a1".repeat(32)
  let hashes = [a, a, a]
  let checked = m.with_sha256(hashes).unwrap()
  hashes[0] = "changed"
  assert_eq(checked.sha256.unwrap()[0], a)
  assert_true(checked.with_sha256([a, a, a]) is Err("already_checksummed"))
  let data = @json.to_json(checked).stringify()
  assert_true(@rescue.parse_manifest(data).unwrap().sha256 == Some([a, a, a]))
  for
    invalid in [
      capture.replace(old="}", new=",\"sha256\":null}"),
      capture.replace(old="}", new=",\"sha256\":[]}"),
      data.replace(old=a, new="f".repeat(63)),
      data.replace(old=a, new="f".repeat(65)),
      data.replace(old=a, new="g".repeat(64)),
    ] {
    assert_true(@rescue.parse_manifest(invalid) is Err(_))
  }
  let slots = [b"", b"", b""]
  assert_true(
    m.recover(slots, observed=Some([a, a, a])) is Err("unexpected_sha256"),
  )
  assert_true(checked.recover(slots) is Err("sha256_required"))
  assert_true(
    checked.recover(slots, observed=Some([a, a, a]))
    is Err("invalid_observation"),
  )
  assert_true(checked.recover([b""]) is Err("slot_count"))
  ignore(checked.sha256.unwrap().pop())
  assert_true(
    checked.recover(slots, observed=Some(["", "", ""])) is Err("invalid_sha256"),
  )
}
