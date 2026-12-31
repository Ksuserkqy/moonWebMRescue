///|
/// Chrome VP8 + Opus profile. Each Opus packet contains 60 ms at 48 kHz.
#derive(Eq, ToJson)
pub struct Audio {
  track : Int32
  channels : Int32
  sample_rate : Int32
}

///|
/// The first two Opus packets initialize a fresh decoder. warmup_until_ms is
/// the first subsequent packet timestamp, never a promise of PCM identity.
#derive(Eq, ToJson)
pub struct AudioWindow {
  packets : Int32
  start_ms : Int32
  last_ms : Int32
  warmup_until_ms : Int32
}

///|
fn audio_settings(b : Bytes, settings : Element, channels : Int32) -> Bool {
  let mut rate = false
  let mut count = false
  let mut depth = false
  settings.children(b, fn(e) {
    match e.id {
      0xb5 => {
        let value = b[e.payload:e.end]
        guard !rate &&
          (
            value.equal_to_bytes(b"\x47\x3b\x80\x00") ||
            value.equal_to_bytes(b"\x40\xe7\x70\x00\x00\x00\x00\x00")
          ) else {
          return false
        }
        rate = true
      }
      0x9f => {
        guard !count && e.uint(b) == Some(channels) else { return false }
        count = true
      }
      0x6264 => {
        guard !depth && e.uint(b) == Some(32) else { return false }
        depth = true
      }
      _ => return false
    }
    true
  }) &&
  rate &&
  count
}

///|
/// Deliberately narrow Chrome layout. Preserve zero-delay timestamps. A
/// pre-skip or codec delay cannot be applied again to a later recovered cut.
fn audio_track(b : Bytes, entry : Element) -> Audio? {
  let mut track = None
  let mut audio = false
  let mut codec = false
  let mut settings = None
  let mut channels = None
  let mut delay = false
  let mut preroll = false
  guard entry.children(b, fn(e) {
      match e.id {
        0xd7 => {
          guard track is None && e.uint(b) is Some(t) && t > 0 && t < 127 else {
            return false
          }
          track = Some(t)
        }
        0x83 => {
          guard !audio && e.uint(b) == Some(2) else { return false }
          audio = true
        }
        0x86 => {
          guard !codec && b[e.payload:e.end].equal_to_bytes(b"A_OPUS") else {
            return false
          }
          codec = true
        }
        0x63a2 => {
          guard channels is None &&
            @opus.inspect_head(b[e.payload:e.end]) is Some(h) &&
            h.input_rate == 48000U &&
            h.pre_skip == 0 &&
            h.gain_q8 == 0 else {
            return false
          }
          channels = Some(h.channels)
        }
        0xe1 => {
          guard settings is None else { return false }
          settings = Some(e)
        }
        0x56aa => {
          guard !delay && e.uint(b) == Some(0) else { return false }
          delay = true
        }
        0x56bb => {
          guard !preroll && e.uint(b) == Some(80000000) else { return false }
          preroll = true
        }
        0x73c5 | 0xec => ()
        _ => return false
      }
      true
    }) &&
    audio &&
    codec &&
    track is Some(t) &&
    settings is Some(e) &&
    channels is Some(n) &&
    audio_settings(b, e, n) else {
    return None
  }
  Some({ track: t, channels: n, sample_rate: 48000, })
}

///|
/// Snapshot committed only after the entire Cluster passes. An audio-only
/// continuation must never enable a predicted VP8 frame after a discontinuity.
priv struct AVProgress {
  first_video : Int32
  last_video : Int32
  first_audio : Int32
  last_audio : Int32
  packets : Int32
  warmup : Int32
}

///|
fn AVProgress::window(self : AVProgress) -> AudioWindow? {
  guard self.warmup >= 0 && self.last_video >= self.warmup else { return None }
  Some({
    start_ms: self.first_audio,
    last_ms: self.last_audio,
    packets: self.packets,
    warmup_until_ms: self.warmup,
  })
}

///|
/// MediaRecorder timestamps jitter around the 60 ms Opus cadence.
let max_opus_step_ms : Int32 = 80

///|
/// Interleaving is non-decreasing globally, strictly increasing per track.
/// A delayed first Opus packet is allowed only at the recording origin.
/// Before it arrives, every adjacent picture must still be within 180 ms.
/// The first Opus packet must be close to the most recent video as well.
/// We keep raw blocks and do not resample, synthesize, or retime packets.
fn parse_av_group(
  b : Bytes,
  start : Int32,
  payload : Int32,
  end : Int32,
  video : Video,
  audio : Audio,
  previous : Int32,
  progress : AVProgress?,
  opening : Bool,
  boundary : String,
  budget : Budget,
) -> Result[Group, Rejection] {
  guard cluster_time(b, payload, end) is Some((ms, first)) else {
    return Err({ reason: "invalid_timecode", ms: None, })
  }
  fn reject(reason : String) -> Result[Group, Rejection] {
    Err({ reason, ms: Some(ms), })
  }
  guard ms >= previous && (ms > previous || progress is Some(_)) else {
    return reject("invalid_timestamp")
  }
  let mut first_video = progress.map(s => s.first_video).unwrap_or(-1)
  let mut last_video = progress.map(s => s.last_video).unwrap_or(-1)
  let mut first_audio = progress.map(s => s.first_audio).unwrap_or(-1)
  let mut last_audio = progress.map(s => s.last_audio).unwrap_or(-1)
  let mut warmup = progress.map(s => s.warmup).unwrap_or(-1)
  let before = progress.map(s => s.packets).unwrap_or(0)
  let mut packets = before
  let mut frames = 0
  let mut starts_with_keyframe = false
  let mut p = first
  let mut last_ms = previous
  while p < end {
    guard budget.visit() else { return reject("scan_limit") }
    guard element(b, p, end) is Some(block) &&
      block.id == 0xa3 &&
      block.end - block.payload >= 5 else {
      return reject("invalid_block")
    }
    let a = block.payload
    let track = b[a].to_int() - 128
    let offset = b[a + 1].to_int() * 256 + b[a + 2].to_int()
    let flags = b[a + 3].to_int()
    guard (p != first || offset == 0) &&
      offset < 32768 &&
      offset <= 0x7fffffff - ms &&
      ms + offset >= last_ms else {
      return reject("invalid_timestamp")
    }
    let pts = ms + offset
    // Only the uninterrupted chain from a keyframe at zero may outlive
    // the ordinary startup bound. Check BEFORE updating either clock.
    if first_audio < 0 && first_video >= 0 && pts - first_video > 180 {
      guard opening &&
        first_video == 0 &&
        pts <= 1000 &&
        pts - last_video <= 180 else {
        return reject("av_skew")
      }
    }
    if track == video.track {
      let key = (flags & 128) != 0
      guard (flags & 0x77) == 0 else { return reject("unsupported_flags") }
      guard first_video >= 0 || key else { return reject("no_keyframe") }
      guard pts > last_video else { return reject("invalid_timestamp") }
      if vp8_issue(b, a + 4, block.end, key, video, flags) is Some(reason) {
        return reject(reason)
      }
      if frames == 0 {
        starts_with_keyframe = key
      }
      if first_video < 0 {
        first_video = pts
      }
      frames += 1
      last_video = pts
    } else if track == audio.track {
      guard flags == 128 &&
        block.end - a - 4 <= 4096 &&
        @opus.inspect_packet(b[a + 4:block.end]) is Some(packet) &&
        packet.samples_48k == 2880 &&
        packet.empty_frames == 0 &&
        (!packet.stereo || audio.channels == 2) else {
        return reject("invalid_opus")
      }
      if last_audio >= 0 {
        let step = pts - last_audio
        guard step >= 40 && step <= max_opus_step_ms else {
          return reject("audio_discontinuity")
        }
      } else {
        first_audio = pts
      }
      if packets == 2 {
        warmup = pts
      }
      packets += 1
      last_audio = pts
    } else {
      return reject("invalid_track")
    }
    // Audio-first startup and all interleaved blocks keep the original
    // limit. A video-only opening remains provisional until window() passes.
    if first_audio >= 0 {
      let earliest = if last_video < 0 {
        first_audio
      } else {
        last_video.min(last_audio)
      }
      guard first_video - first_audio <= 180 && pts - earliest <= 180 else {
        return reject("av_skew")
      }
    }
    last_ms = pts
    p = block.end
  }
  guard p > first else { return reject("empty_cluster") }
  guard first_video >= 0 else { return reject("no_keyframe") }
  Ok({
    start,
    end,
    ms,
    last_ms,
    frames,
    boundary,
    alpha: false,
    audio_packets: packets - before,
    starts_with_keyframe,
    progress: Some({
      first_video,
      last_video,
      first_audio,
      last_audio,
      packets,
      warmup,
    }),
  })
}

///|
/// Signed first Opus PTS minus first VP8 PTS. Count only pictures strictly
/// before the first sound packet, never a picture with the same timestamp.
#derive(Eq, ToJson)
pub struct TrackStart {
  offset_ms : Int32
  leading_frames : Int32
  first_packet : Source
}

///|
/// Reuse the validated packet cursor only up to the first Opus payload.
/// Audio and video timestamps are nondecreasing in storage order.
fn Media::track_start(
  self : Media,
  video : Video,
  window : AudioWindow,
) -> TrackStart? {
  let mut count = 0
  for packet in self.packets_from(video, self.start) {
    if packet.stream == Opus {
      return Some({
        offset_ms: packet.pts_ms - self.start_ms,
        leading_frames: count,
        first_packet: packet.source,
      })
    }
    if packet.stream == VP8 && packet.pts_ms < window.start_ms {
      count += 1
    }
  }
  None
}
