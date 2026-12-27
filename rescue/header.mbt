///|
/// Video profile confirmed from Tracks before looking at any frame data.
#derive(Eq, ToJson)
pub struct Video {
  track : Int32
  width : Int32
  height : Int32
  alpha_mode : Bool
}

///|
priv struct Header {
  end : Int32
  video : Video
  audio : Audio?
  init : Bytes
}

///|
/// Only the EBML header uses these defaults. A writer may have a version
/// larger than our supported reader version, so keep all 64 unsigned bits.
fn Element::header_uint(self : Element, b : Bytes, empty : UInt64) -> UInt64? {
  guard self.end - self.payload <= 8 else { return None }
  guard self.end != self.payload else { return Some(empty) }
  let mut value : UInt64 = 0
  for i in self.payload..<self.end {
    value = (value << 8) | b[i].to_uint64()
  }
  Some(value)
}

///|
/// RFC 8794 sections 6.1 and 11.2. Check dependencies after visiting all
/// children: DocTypeReadVersion is allowed to precede DocTypeVersion.
fn is_webm(b : Bytes, ebml : Element) -> Bool {
  let seen : Array[Int32] = []
  let mut version : UInt64 = 1
  let mut required : UInt64 = 1
  guard ebml.id == 0x1a45dfa3 &&
    ebml.children(b, fn(e) {
      guard !seen.contains(e.id) else { return false }
      match e.id {
        0x4282 => {
          guard b[e.payload:e.end].equal_to_bytes(b"webm") else { return false }
        }
        0x4286 => {
          guard e.header_uint(b, 1) is Some(v) && v > 0 else { return false }
        }
        0x42f7 => {
          guard e.header_uint(b, 1) == Some(1) else { return false }
        }
        0x42f2 => {
          guard e.header_uint(b, 4) == Some(4) else { return false }
        }
        0x42f3 => {
          guard e.header_uint(b, 8) == Some(8) else { return false }
        }
        0x4287 => {
          guard e.header_uint(b, 1) is Some(v) else { return false }
          version = v
        }
        0x4285 => {
          guard e.header_uint(b, 1) is Some(v) else { return false }
          required = v
        }
        // Only the seven recognized singleton fields enter this set.
        _ => return true
      }
      seen.push(e.id)
      true
    }) else {
    return false
  }
  seen.contains(0x4282) && required >= 1 && required <= 4 && required <= version
}

///|
fn valid_info(b : Bytes, info : Element) -> Bool {
  // The default TimestampScale is also one millisecond.
  let mut scale = false
  info.children(b, fn(e) {
    guard e.id == 0x2ad7b1 else { return true }
    guard !scale && e.uint(b) == Some(1000000) else { return false }
    scale = true
    true
  })
}

///|
fn track_profile(b : Bytes, tracks : Element) -> (Video, Audio?)? {
  let entries = []
  guard tracks.children(b, fn(e) {
      guard e.id == 0xae else { return e.id == 0xec }
      guard entries.length() < 2 else { return false }
      entries.push(e)
      true
    }) &&
    entries.get(0) is Some(first) &&
    video_track(b, first) is Some(video) else {
    return None
  }
  guard entries.get(1) is Some(second) else { return Some((video, None)) }
  guard audio_track(b, second) is Some(audio) && audio.track != video.track else {
    return None
  }
  Some((video, Some(audio)))
}

///|
fn video_track(b : Bytes, track : Element) -> Video? {
  let mut number = None
  let mut video = false
  let mut codec = false
  let mut dimensions = None
  guard track.children(b, fn(e) {
      match e.id {
        0xd7 => {
          guard number is None && e.uint(b) is Some(n) && n > 0 && n < 127 else {
            return false
          }
          number = Some(n)
        }
        0x83 => {
          guard !video && e.uint(b) == Some(1) else { return false }
          video = true
        }
        0x86 => {
          guard !codec && b[e.payload:e.end].equal_to_bytes(b"V_VP8") else {
            return false
          }
          codec = true
        }
        0xe0 => {
          guard dimensions is None else { return false }
          dimensions = Some(e)
        }
        // ContentEncodings, TrackTimestampScale, TrackOffset, CodecDelay and Audio.
        0x6d80 | 0x23314f | 0x537f | 0x56aa | 0xe1 => return false
        _ => ()
      }
      true
    }) &&
    video &&
    codec &&
    number is Some(track_id) &&
    dimensions is Some(settings) else {
    return None
  }
  let mut w = None
  let mut h = None
  let mut alpha = None
  guard settings.children(b, fn(e) {
      match e.id {
        0xb0 => {
          guard w is None && e.uint(b) is Some(n) else { return false }
          w = Some(n)
        }
        0xba => {
          guard h is None && e.uint(b) is Some(n) else { return false }
          h = Some(n)
        }
        // Chromium may declare AlphaMode even for opaque SimpleBlocks.
        0x53c0 => {
          guard alpha is None &&
            e.uint(b) is Some(mode) &&
            (mode == 0 || mode == 1) else {
            return false
          }
          alpha = Some(mode == 1)
        }
        _ => ()
      }
      true
    }) &&
    w is Some(width) &&
    h is Some(height) &&
    width > 0 &&
    height > 0 &&
    width <= 16383 &&
    height <= 16383 else {
    return None
  }
  Some({ track: track_id, width, height, alpha_mode: alpha.unwrap_or(false), })
}

///|
/// Read top-level elements in order. Never promote damaged media before the
/// first valid random access point to initialization data.
fn parse_header(b : Bytes, available : Int32) -> Result[Header, String] {
  guard element(b, 0, b.length()) is Some(ebml) else {
    return Err("invalid_ebml")
  }
  guard ebml.end <= 1048576 else { return Err("header_limit") }
  guard is_webm(b, ebml) else { return Err("invalid_ebml") }
  guard b.length() - ebml.end >= 5 &&
    b[ebml.end:ebml.end + 4].equal_to_bytes(b"\x18\x53\x80\x67") &&
    read_size(b, ebml.end + 4, b.length()) is Some(size) else {
    return Err("invalid_segment")
  }
  if size.value is Some(n) && n < (available - size.payload).to_int64() {
    return Err("outside_segment")
  }
  let mut pos = size.payload
  let mut info = false
  let mut tracks = None
  let mut count = 0
  while pos < b.length() {
    // A cut inside the very first ID does not invalidate complete Info
    // and Tracks. Leave the prefix in the run for the discard report.
    if b[pos:].has_prefix(cluster_id) ||
      (b.length() - pos < 4 && cluster_id[:].has_prefix(b[pos:])) {
      break
    }
    guard element(b, pos, b.length()) is Some(e) else {
      return Err("invalid_header")
    }
    count += 1
    // Large Void and index elements are skipped in constant time. Only the
    // containers actually inspected or copied need a size cap.
    guard count <= 4096 &&
      (!(e.id is (0x1549a966 | 0x1654ae6b)) || e.end - pos <= 1048576) else {
      return Err("header_limit")
    }
    match e.id {
      0x1549a966 => {
        guard !info && valid_info(b, e) else { return Err("invalid_info") }
        info = true
      }
      0x1654ae6b => {
        guard tracks is None else { return Err("duplicate_tracks") }
        tracks = Some(e)
      }
      // SeekHead, Void, Tags and Cues are never copied to outputs.
      0x114d9b74 | 0xec | 0x1254c367 | 0x1c53bb6b => ()
      _ => return Err("unsupported_header")
    }
    pos = e.end
  }
  guard info && tracks is Some(t) && track_profile(b, t) is Some((video, audio)) else {
    return Err("unsupported_tracks")
  }
  // Unbounded Segment + Info (scale, muxer, writer). Do not retain stale
  // durations, indexes or offsets after removing bytes from a recording.
  let init = @buffer.Buffer()
  init.write_bytesview(b[:ebml.end])
  init.write_bytesview(b"\x18\x53\x80\x67\x01\xff\xff\xff\xff\xff\xff\xff")
  init.write_bytesview(b"\x15\x49\xa9\x66\xa1\x2a\xd7\xb1\x83\x0f\x42\x40")
  init.write_bytesview(b"\x4d\x80\x8aWebMRescue\x57\x41\x8aWebMRescue")
  init.write_bytesview(b[t.start:t.end])
  Ok({ end: pos, video, audio, init: init.to_bytes(), })
}
