///|
let cluster_id : Bytes = b"\x1f\x43\xb6\x75"

///|
priv struct Group {
  start : Int32
  end : Int32
  ms : Int32
  last_ms : Int32
  frames : Int32
  boundary : String
  alpha : Bool
  progress : AVProgress?
  audio_packets : Int32
  starts_with_keyframe : Bool
}

///|
priv struct Rejection {
  reason : String
  ms : Int32?
}

///|
/// Read the uncompressed frame tag, not the compressed bitstream. The first
/// partition must fit after the 3-byte tag (+ 7 bytes on a keyframe).
/// Frame lookup and decoder counts assume one displayed picture per block.
/// Never drop a hidden reference picture while keeping its dependents.
fn vp8_issue(
  b : Bytes,
  p : Int32,
  end : Int32,
  key : Bool,
  video : Video,
  flags : Int32,
  invalid~ : String = "invalid_vp8",
) -> String? {
  let header = if key { 10 } else { 3 }
  guard end - p > header else { return Some(invalid) }
  let tag = b[p].to_int() | (b[p + 1].to_int() << 8) | (b[p + 2].to_int() << 16)
  let partition = tag >> 5
  guard ((tag & 1) == 0) == key &&
    (tag & 8) == 0 &&
    partition > 0 &&
    partition < end - p - header else {
    return Some(invalid)
  }
  // Matroska Invisible and VP8 show_frame are independent signals.
  if (flags & 0x08) != 0 || (tag & 0x10) == 0 {
    return Some("unsupported_invisible")
  }
  if key {
    guard b[p + 3:p + 6].equal_to_bytes(b"\x9d\x01\x2a") &&
      (b[p + 6].to_int() | ((b[p + 7].to_int() & 63) << 8)) == video.width &&
      (b[p + 8].to_int() | ((b[p + 9].to_int() & 63) << 8)) == video.height else {
      return Some(invalid)
    }
  }
  None
}

///|
fn cluster_time(b : Bytes, payload : Int32, end : Int32) -> (Int32, Int32)? {
  guard element(b, payload, end) is Some(time) &&
    time.id == 0xe7 &&
    time.uint(b) is Some(ms) else {
    return None
  }
  Some((ms, time.end))
}

///|
fn parse_group(
  b : Bytes,
  start : Int32,
  payload : Int32,
  end : Int32,
  video : Video,
  previous : Int32,
  can_continue : Bool,
  boundary : String,
  budget : Budget,
) -> Result[Group, Rejection] {
  guard cluster_time(b, payload, end) is Some((ms, first)) else {
    return Err({ reason: "invalid_timecode", ms: None, })
  }
  fn reject(reason : String) -> Result[Group, Rejection] {
    Err({ reason, ms: Some(ms), })
  }
  let mut p = first
  let mut frames = 0
  let mut last_ms = previous
  let mut alpha = false
  let mut starts_with_keyframe = false
  while p < end {
    guard budget.visit() else { return reject("scan_limit") }
    guard element(b, p, end) is Some(item) else {
      return reject("invalid_block")
    }
    guard frames == 0 || alpha == (item.id == 0xa0) else {
      return reject("mixed_block_layout")
    }
    alpha = item.id == 0xa0
    let (block, group_key) = match item.id {
      0xa3 => (item, false)
      0xa0 => {
        guard alpha_block(b, item, video, last_ms) is Some(pair) else {
          return reject("invalid_alpha_block")
        }
        let plane = pair.2
        if vp8_issue(
            b,
            plane.payload,
            plane.end,
            pair.1,
            video,
            0,
            invalid="invalid_alpha_block",
          )
          is Some(reason) {
          return reject(reason)
        }
        (pair.0, pair.1)
      }
      _ => return reject("invalid_block")
    }
    let a = block.payload
    guard block.end - a >= 4 && b[a].to_int() == 128 + video.track else {
      return reject("invalid_track")
    }
    let offset = b[a + 1].to_int() * 256 + b[a + 2].to_int()
    let flags = b[a + 3].to_int()
    let key = if alpha { group_key } else { (flags & 128) != 0 }
    // Check Invisible together with the VP8 tag. Only SimpleBlock has
    // separate key and discardable bits.
    guard (flags & (if alpha { 0xf7 } else { 0x76 })) == 0 else {
      return reject("unsupported_flags")
    }
    if frames == 0 {
      guard offset == 0 else { return reject("invalid_timestamp") }
      // A Cluster is a container boundary. A new segment, or the start of
      // a paired alpha stream, still needs independent decoder state.
      guard key || (can_continue && !alpha) else {
        return reject("no_keyframe")
      }
      starts_with_keyframe = key
    }
    // Profile: nonnegative signed offsets, strictly increasing presentation time.
    guard offset < 32768 && offset <= 0x7fffffff - ms && ms + offset > last_ms else {
      return reject("invalid_timestamp")
    }
    if vp8_issue(b, a + 4, block.end, key, video, flags) is Some(reason) {
      return reject(reason)
    }
    frames += 1
    last_ms = ms + offset
    p = item.end
  }
  guard frames > 0 else { return reject("empty_cluster") }
  Ok({
    start,
    end,
    ms,
    last_ms,
    frames,
    boundary,
    alpha,
    progress: None,
    audio_packets: 0,
    starts_with_keyframe,
  })
}

///|
/// Only a torn sibling ID, a partial block header, or a declared block body
/// that crosses the run boundary can justify ending a live Cluster early.
/// A reserved VINT, oversized block, or arbitrary garbage is not a cut.
fn torn_child(b : Bytes, p : Int32) -> Bool {
  if b.length() - p < 4 && cluster_id[:].has_prefix(b[p:]) {
    return true
  }
  guard b[p] == 0xa3 || b[p] == 0xa0 else { return false }
  if b.length() - p == 1 {
    return true
  }
  guard b[p + 1] != 0 else { return false }
  match read_size(b, p + 1, b.length()) {
    None => {
      // A partial VINT can already imply a size beyond the input limit.
      // Zero extension gives its lower bound without reading past the cut.
      let encoded = b[p + 1:].to_owned() + Bytes::make(7, 0)
      read_size(encoded, 0, encoded.length()) is Some(s) &&
      s.value is Some(n) &&
      n <= 268435456L
    }
    Some(s) =>
      s.value is Some(n) && n <= 268435456L && s.end(b.length()) is None
  }
}

///|
/// Cues, Tags and SeekHead are siblings of Cluster. Void is global and
/// cannot terminate an unknown-sized Cluster. Only inspect element boundaries.
fn segment_metadata(b : Bytes, p : Int32) -> Bool {
  let tail = b[p:]
  tail.has_prefix(b"\x1c\x53\xbb\x6b") ||
  tail.has_prefix(b"\x12\x54\xc3\x67") ||
  tail.has_prefix(b"\x11\x4d\x9b\x74")
}

///|
/// Walk child sizes for live WebM. Looking for the next four magic bytes
/// directly would split a perfectly good compressed frame. A gap does not
/// prove a Cluster ends, even when it falls exactly between two blocks.
fn live_end(
  b : Bytes,
  payload : Int32,
  anchored : Bool,
  at_eof : Bool,
  keep_prefix : Bool,
  budget : Budget,
) -> Result[(Int32, String), String] {
  let mut p = payload
  while p < b.length() {
    guard budget.visit() else { return Err("scan_limit") }
    if b[p:].has_prefix(cluster_id) {
      return Ok((p, "next_cluster"))
    }
    // At a proven boundary the sibling ID alone closes the live Cluster.
    // After resynchronization still require the entire metadata element.
    if segment_metadata(b, p) &&
      (anchored || element(b, p, b.length()) is Some(_)) {
      return Ok((p, "metadata"))
    }
    guard element(b, p, b.length()) is Some(e) else {
      if keep_prefix && torn_child(b, p) {
        return Ok((p, "prefix"))
      }
      return Err("truncated_live_cluster")
    }
    p = e.end
  }
  if at_eof {
    Ok((p, "eof"))
  } else if keep_prefix {
    Ok((p, "prefix"))
  } else {
    Err("unconfirmed_end")
  }
}

///|
/// At a known boundary, even a rejected finite Cluster owns its entire
/// payload. After a gap, an unconfirmed marker cannot hide the next candidate.
fn candidate(
  b : Bytes,
  pos : Int32,
  video : Video,
  audio : Audio?,
  progress : AVProgress?,
  opening : Bool,
  previous : Int32,
  can_continue : Bool,
  anchored : Bool,
  at_eof : Bool,
  keep_prefix : Bool,
  budget : Budget,
) -> (Int32, Result[Group, Rejection]) {
  guard read_size(b, pos + 4, b.length()) is Some(size) else {
    return (pos + 1, Err({ reason: "invalid_size", ms: None, }))
  }
  let bounds = match size.value {
    None =>
      live_end(
        b,
        size.payload,
        anchored,
        at_eof,
        anchored && keep_prefix && audio is None,
        budget,
      )
    Some(_) =>
      match size.end(b.length()) {
        Some(end) => Ok((end, "size"))
        None => Err("truncated_cluster")
      }
  }
  let (end, boundary) = match bounds {
    Ok(span) => span
    Err(reason) => {
      let ms = cluster_time(b, size.payload, b.length()).map(t => t.0)
      return (if anchored { b.length() } else { pos + 1 }, Err({ reason, ms, }))
    }
  }
  let result = match audio {
    None =>
      parse_group(
        b,
        pos,
        size.payload,
        end,
        video,
        previous,
        can_continue,
        boundary,
        budget,
      )
    Some(track) =>
      parse_av_group(
        b,
        pos,
        size.payload,
        end,
        video,
        track,
        previous,
        progress,
        opening,
        boundary,
        budget,
      )
  }
  let next = if boundary == "prefix" {
    b.length()
  } else if anchored || result is Ok(_) {
    end
  } else {
    pos + 1
  }
  (next, result)
}
