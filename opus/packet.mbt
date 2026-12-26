///|
/// One self-contained RFC 6716 packet. Counts are per channel at 48 kHz.
/// A zero-length frame is legal framing but does not carry a coded signal.
#derive(Eq, ToJson)
pub struct Packet {
  frames : Int32
  samples_48k : Int32
  stereo : Bool
  vbr : Bool
  empty_frames : Int32
  padding : Int32
}

///|
/// The frame length table is indexed by the five configuration bits in TOC.
fn frame_samples(config : Int32) -> Int32 {
  if config < 12 {
    if (config & 3) == 3 {
      2880
    } else {
      480 << (config & 3)
    }
  } else if config < 16 {
    480 << (config & 1)
  } else {
    120 << (config & 3)
  }
}

///|
/// Inspect a normal (not self-delimiting) Opus packet without decoding it.
/// Checks frame counts, 120 ms duration, padding and every implicit/explicit
/// size. The input is borrowed; the number of frames is bounded by 48.
pub fn inspect_packet(bytes : BytesView) -> Packet? {
  guard bytes.length() > 0 else { return None }
  let toc = bytes[0].to_int()
  let code = toc & 3
  let samples = frame_samples(toc >> 3)
  let mut p = 1
  let mut end = bytes.length()
  let mut frames = if code == 0 { 1 } else { 2 }
  let mut vbr = code == 2
  if code == 3 {
    guard p < end else { return None }
    let control = bytes[p].to_int()
    p += 1
    frames = control & 63
    guard frames > 0 && frames * samples <= 5760 else { return None }
    vbr = (control & 128) != 0
    if (control & 64) != 0 {
      while true {
        guard p < end else { return None }
        let n = bytes[p].to_int()
        p += 1
        // Each continuation represents 254 trailing bytes plus its own byte.
        end -= if n == 255 { 254 } else { n }
        guard p <= end else { return None }
        if n != 255 {
          break
        }
      }
    }
  }
  let mut empty = 0
  if vbr {
    let mut declared = 0
    for _ in 1..<frames {
      guard p < end else { return None }
      let n = bytes[p].to_int()
      p += 1
      if n >= 252 {
        guard p < end else { return None }
        declared += n + 4 * bytes[p].to_int()
        p += 1
      } else {
        declared += n
        if n == 0 {
          empty += 1
        }
      }
      guard declared <= end - p else { return None }
    }
    let final_size = end - p - declared
    guard final_size <= 1275 else { return None }
    if final_size == 0 {
      empty += 1
    }
  } else {
    let total = end - p
    guard total % frames == 0 && total / frames <= 1275 else { return None }
    if total == 0 {
      empty = frames
    }
  }
  Some({
    frames,
    samples_48k: frames * samples,
    stereo: (toc & 4) != 0,
    vbr,
    empty_frames: empty,
    padding: bytes.length() - end,
  })
}
