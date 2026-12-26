///|
/// Version 1 identification header with mapping family zero (mono or stereo).
/// input_rate is informational. Opus pre-skip always uses the 48 kHz clock.
#derive(Eq, ToJson)
pub struct Identification {
  channels : Int32
  pre_skip : Int32
  input_rate : UInt32
  gain_q8 : Int32
}

///|
/// Inspect the exact 19-byte OpusHead profile defined by RFC 7845 §5.1.
pub fn inspect_head(bytes : BytesView) -> Identification? {
  guard bytes.length() == 19 &&
    bytes[:8].equal_to_bytes(b"OpusHead") &&
    bytes[8] == 1 &&
    (bytes[9] == 1 || bytes[9] == 2) &&
    bytes[18] == 0 else {
    return None
  }
  let gain = bytes[16].to_int() + 256 * bytes[17].to_int()
  let mut rate = 0U
  for i in 0..<4 {
    rate = (rate << 8) | bytes[15 - i].to_int().reinterpret_as_uint()
  }
  Some({
    channels: bytes[9].to_int(),
    pre_skip: bytes[10].to_int() + 256 * bytes[11].to_int(),
    input_rate: rate,
    gain_q8: if gain < 32768 {
      gain
    } else {
      gain - 65536
    },
  })
}
