///|
test "all TOCs, sample durations and stereo flags" {
  let expected = [
    480, 960, 1920, 2880, 480, 960, 1920, 2880, 480, 960, 1920, 2880, 480, 960, 480,
    960, 120, 240, 480, 960, 120, 240, 480, 960, 120, 240, 480, 960, 120, 240, 480,
    960,
  ]
  for toc in 0..<256 {
    let code = toc & 3
    let rest = match code {
      0 => b"\xab"
      1 => b"\xaa\xbb"
      2 => b"\x01\xaa\xbb\xcc"
      _ => b"\x02\x01\x02"
    }
    let packet = Bytes::make(1, toc.to_byte()) + rest
    let info = @opus.inspect_packet(packet[:]).unwrap()
    assert_eq(info.frames, if code == 0 { 1 } else { 2 })
    assert_eq(info.samples_48k, info.frames * expected[toc >> 3])
    assert_eq(info.stereo, (toc & 4) != 0)
    assert_eq(info.vbr, code == 2)
    assert_eq(info.empty_frames, 0)
  }
}

///|
test "count, padding chains, lengths and the 120ms ceiling" {
  for
    bad in [
      b"",
      b"\xfb",
      b"\xfb\x00",
      b"\xfb\x07",
      b"\xfb\x41",
      b"\xfb\x41\xff",
      b"\xfb\x41\x04\x00",
      b"\x01\x00",
      b"\x02",
      b"\x02\xfc",
      b"\x02\x03\x00\x00",
      b"\xfb\x83\x01\x02\xaa",
      b"\xfb\xc2\x01\x01\xbb",
      b"\x00" + Bytes::make(1276, 0),
      b"\x01" + Bytes::make(2552, 0),
      b"\x02\x00" + Bytes::make(1276, 0),
      b"\xfb\x83\x00\x00" + Bytes::make(1276, 0),
    ] {
    assert_true(@opus.inspect_packet(bad[:]) is None)
  }
  let constant = b"\xfb\x03\x00\x11\x22"
  assert_eq(@opus.inspect_packet(constant[:]).unwrap().samples_48k, 2880)
  let variable = b"\xfb\xc3\xff\x02\x00\xfc\x00" + Bytes::make(509, 0)
  let value = @opus.inspect_packet(variable[:]).unwrap()
  assert_eq(value.empty_frames, 1)
  assert_eq(value.padding, 256)
  assert_true(value.vbr)
  let largest = b"\x02\xff\xff" + Bytes::make(2550, 0)
  assert_eq(@opus.inspect_packet(largest[:]).unwrap().empty_frames, 0)
  let longest = b"\x83\x30"
  assert_eq(@opus.inspect_packet(longest[:]).unwrap().samples_48k, 5760)
  assert_eq(@opus.inspect_packet(longest[:]).unwrap().empty_frames, 48)
  let over = b"\x83\x31"
  assert_true(@opus.inspect_packet(over[:]) is None)
}

///|
test "OpusHead version 1 family zero, signed gain and all cuts" {
  let h = b"OpusHead\x01\x02\x38\x01\x80\xbb\x00\x00\xfe\xff\x00"
  for i in 0..<h.length() {
    assert_true(@opus.inspect_head(h[:i]) is None)
  }
  for
    invalid in [
      h + b"\x00",
      b"opusHead" + h[8:].to_owned(),
      b"OpusHead\x02" + h[9:].to_owned(),
      b"OpusHead\x01\x03" + h[10:].to_owned(),
      h[:18].to_owned() + b"\x01",
    ] {
    assert_true(@opus.inspect_head(invalid[:]) is None)
  }
  let header = @opus.inspect_head(h[:]).unwrap()
  assert_eq(header.channels, 2)
  assert_eq(header.pre_skip, 312)
  assert_eq(header.input_rate, 48000U)
  assert_eq(header.gain_q8, -2)
}

///|
test "VBR counts empty final frames even when other frames contain data" {
  let packet = b"\xfb\x83\x01\x02\x11\x22\x33"
  let result = @opus.inspect_packet(packet[:]).unwrap()
  assert_true(result.vbr)
  assert_eq(result.frames, 3)
  assert_eq(result.empty_frames, 1)
  assert_eq(result.samples_48k, 2880)
  assert_true(@opus.inspect_packet(packet[:packet.length() - 1]) is None)
}
