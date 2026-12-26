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
test "generic JSON decoding enforces the same manifest invariants" {
  let clean : @rescue.Manifest = @json.from_json(@json.parse(capture))
  let slots = [b"", b"second", b""]
  assert_true(
    clean.recover(slots).unwrap().report ==
    @rescue.recover(slots, base=98).report,
  )
  let a = "a1".repeat(32)
  assert_true(clean.with_sha256([a]) is Err("invalid_sha256"))
  assert_true(clean.with_sha256([a, a, ""]) is Err("invalid_sha256"))
  let signed = clean.with_sha256([a, a, a]).unwrap()
  let again : @rescue.Manifest = @json.from_json(@json.to_json(signed))
  assert_eq(again.filename(2), Some("clip-100.bin"))
  assert_true(again.sha256 == signed.sha256)
  for
    invalid in [
      capture.replace(old="parts", new=".."),
      capture.replace(old="NN.bin", new="/NN.bin"),
      capture.replace(old=":3", new=":false"),
      capture.replace(old="VP8", new=" ".repeat(65536) + "VP8"),
      capture.replace(old="clip-", new="../"),
      capture.replace(old="98", new="2147483647"),
      capture.replace(old="98", new="-1"),
      capture.replace(old="98", new="1.5"),
      capture.replace(old=":3", new=":0"),
      capture.replace(old=":3", new=":65537"),
      capture.replace(old="VP8", new="AV1"),
      capture.replace(old="}", new=",\"sha256\":null}"),
      capture.replace(old="}", new=",\"sha256\":[]}"),
      capture.replace(old="}", new=",\"sha256\":[1,2,3]}"),
      capture.replace(old="}", new=",\"sha256\":[\"a\",\"b\",\"c\"]}"),
    ] {
    assert_true(@rescue.parse_manifest(invalid) is Err(_))
    let raw = @json.parse(invalid)
    let decoded : @rescue.Manifest? = Some(@json.from_json(raw)) catch {
      _ => None
    }
    assert_true(decoded is None)
    let nested : Array[@rescue.Manifest]? = Some(
      @json.from_json(Json::array([@json.to_json(clean), raw])),
    ) catch {
      _ => None
    }
    assert_true(nested is None)
  }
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
