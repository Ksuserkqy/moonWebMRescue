///|
/// Strict temporal neighbors and an exact video PTS match. Neighbors may
/// belong to different segments. Their separation is not a gap duration.
#derive(Eq, ToJson)
pub struct FrameWindow {
  before : FrameTrace?
  exact : FrameTrace?
  after : FrameTrace?
}

///|
/// First video Cluster ending at or after ms, or the number of anchors.
fn Media::anchor_at(self : Media, ms : Int32) -> Int32 {
  let mut lo = 0
  let mut hi = self.anchors.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if self.anchors[mid].last_ms < ms {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// Group each validated color packet with its own optional alpha packet.
/// Skip audio even when the audio and video presentation times coincide.
fn Media::pictures_from(
  self : Media,
  video : Video,
  index : Int32,
  start : Int32,
) -> Iter[FrameTrace] {
  let packets = self.packets_from(video, start).filter(p => p.stream != Opus)
  let mut pending = packets.next()
  Iter(fn() {
    guard pending is Some(color) else { return None }
    pending = packets.next()
    let alpha = if pending is Some(plane) && plane.stream == Alpha {
      pending = packets.next()
      Some(plane.source)
    } else {
      None
    }
    Some({
      segment_index: index,
      pts_ms: color.pts_ms,
      key: color.key,
      source: color.source,
      alpha,
    })
  })
}

///|
/// Inspect the retained video frames immediately before, at and after a
/// timestamp. No picture is assigned to an unobserved time. At a recording
/// boundary the unavailable side is None. No fixed frame rate is assumed.
pub fn Recovery::frame_window(self : Recovery, ms : Int32) -> FrameWindow {
  let mut before = None
  let mut exact = None
  if self.report.video is Some(video) {
    for index, media in self.media {
      // At the first PTS of a segment, the previous segment may still
      // contribute the left neighbor. Never subtract one from a timestamp.
      if self.media.get(index + 1) is Some(next) && next.start_ms < ms {
        continue
      }
      let start = media.anchors[(media.anchor_at(ms) - 1).max(0)].start
      for frame in media.pictures_from(video, index, start) {
        if frame.pts_ms < ms {
          before = Some(frame)
        } else if frame.pts_ms == ms {
          exact = Some(frame)
        } else {
          return { before, exact, after: Some(frame), }
        }
      }
    }
  }
  { before, exact, after: None, }
}

///|
/// Look up the last retained video frame at or before t_ms only within a
/// segment's inclusive first/last video timestamps. Do not extrapolate across
/// a gap, the audio preroll, or the unknown duration of a segment's last frame.
pub fn Recovery::frame_at(self : Recovery, t_ms : Int32) -> FrameTrace? {
  let window = self.frame_window(t_ms)
  if window.exact is Some(_) {
    return window.exact
  }
  guard window.before is Some(left) &&
    window.after is Some(right) &&
    left.segment_index == right.segment_index else {
    return None
  }
  Some(left)
}

///|
/// Borrow the VP8 decode sequence from the most recent video keyframe
/// through exactly pts_ms, with each paired Alpha immediately after its
/// color packet. No Opus, earlier segment or future packet is returned.
/// Returns None for a non-frame time, including any time within a gap.
/// Every call creates an independent iterator and does not decode media.
pub fn Recovery::frame_packets(
  self : Recovery,
  pts_ms : Int32,
) -> Iter[Packet]? {
  guard self.report.video is Some(video) else { return None }
  for media in self.media {
    if media.last_ms < pts_ms {
      continue
    }
    guard pts_ms >= media.start_ms else { return None }
    let start = media.anchors[media.anchor_at(pts_ms)].decode_start
    // A Cluster may contain a later random-access point. Locate it before
    // yielding so a decoder never has to consume an older group of pictures.
    let mut key_ms = -1
    for p in media.packets_from(video, start) {
      if p.pts_ms > pts_ms {
        break
      }
      if p.stream != VP8 {
        continue
      }
      if p.key {
        key_ms = p.pts_ms
      }
      if p.pts_ms == pts_ms && key_ms >= 0 {
        return Some(
          media
          .packets_from(video, start)
          .take_while(pkt => pkt.pts_ms <= pts_ms)
          .filter(pkt => pkt.stream != Opus && pkt.pts_ms >= key_ms),
        )
      }
    }
    return None
  }
  None
}
