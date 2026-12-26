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
