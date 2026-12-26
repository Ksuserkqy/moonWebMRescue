///|
/// Independent decoder streams. Alpha carries its own VP8 reference state.
#derive(Eq, Debug)
pub(all) enum Stream {
  VP8
  Alpha
  Opus
}

///|
/// One encoded decoder input. media_offset counts from the segment's first
/// Cluster ID, excluding the rebuilt header. payload borrows the original run.
/// source locates exactly those payload bytes, excluding container metadata.
pub struct Packet {
  stream : Stream
  pts_ms : Int32
  key : Bool
  media_offset : Int32
  source : Source
  payload : BytesView
}

///|
/// Iterate accepted packets on demand, without materializing a WebM or
/// allocating an index per frame. Each call returns an independent cursor.
/// Color is emitted immediately before its paired alpha packet.
pub fn Recovery::packets(self : Recovery, index : Int32) -> Iter[Packet]? {
  guard self.media.get(index) is Some(media) && self.report.video is Some(video) else {
    return None
  }
  Some(media.packets_from(video, media.start))
}

///|
fn Media::packets_from(
  self : Media,
  video : Video,
  anchor : Int32,
) -> Iter[Packet] {
  let b = self.run.data
  let start = self.start
  let end = self.end
  let mut p = anchor
  let mut base = 0
  let mut previous = -1
  let mut pending : Packet? = None
  Iter(fn() {
    if pending is Some(packet) {
      pending = None
      return Some(packet)
    }
    guard p < end else { return None }
    // We advance exclusively by validated element sizes. Marker bytes in a
    // frame are never inspected. A segment always starts at a Cluster ID.
    if b[p:end].has_prefix(cluster_id) {
      guard read_size(b, p + 4, end) is Some(size) &&
        cluster_time(b, size.payload, end) is Some((ms, first)) else {
        return None
      }
      p = first
      base = ms
    }
    guard element(b, p, end) is Some(item) else { return None }
    let (block, key, plane) = match item.id {
      0xa3 => {
        guard item.end - item.payload >= 4 else { return None }
        (item, (b[item.payload + 3].to_int() & 128) != 0, None)
      }
      0xa0 => {
        guard alpha_block(b, item, video, previous) is Some((color, key, alpha)) else {
          return None
        }
        (color, key, Some(alpha))
      }
      _ => return None
    }
    let a = block.payload
    guard block.end - a > 4 else { return None }
    let offset = b[a + 1].to_int() * 256 + b[a + 2].to_int()
    guard offset <= 0x7fffffff - base else { return None }
    let pts_ms = base + offset
    let stream = if b[a].to_int() == video.track + 128 { VP8 } else { Opus }
    if plane is Some(alpha) {
      pending = Some({
        stream: Alpha,
        pts_ms,
        key,
        media_offset: alpha.payload - start,
        source: self.run.source(alpha.payload, alpha.end),
        payload: b[alpha.payload:alpha.end],
      })
    }
    p = item.end
    previous = pts_ms
    Some({
      stream,
      pts_ms,
      key,
      media_offset: a + 4 - start,
      source: self.run.source(a + 4, block.end),
      payload: b[a + 4:block.end],
    })
  })
}

///|
/// Source of one retained video packet and its optional alpha plane.
/// segment_index is zero-based. pts_ms is the actual frame time.
#derive(Eq, ToJson)
pub struct FrameTrace {
  segment_index : Int32
  pts_ms : Int32
  key : Bool
  source : Source
  alpha : Source?
}

///|
/// Look up the last retained video frame at or before t_ms only within a
/// segment's inclusive first/last video timestamps. Do not extrapolate across
/// a gap, the audio preroll, or the unknown duration of a segment's last frame.
pub fn Recovery::frame_at(self : Recovery, t_ms : Int32) -> FrameTrace? {
  guard self.report.video is Some(video) else { return None }
  for index, media in self.media {
    if t_ms < media.start_ms {
      break
    }
    if t_ms > media.last_ms {
      continue
    }
    // Find the last video cluster known to end no later than t_ms. Its
    // last picture can remain current until the next video PTS.
    let mut lo = 0
    let mut hi = media.anchors.length()
    while lo < hi {
      let mid = (lo + hi) / 2
      if media.anchors[mid].0 <= t_ms {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    let position = media.anchors[(lo - 1).max(0)].1
    let mut trace : FrameTrace? = None
    for pkt in media.packets_from(video, position) {
      if pkt.pts_ms > t_ms {
        break
      }
      match pkt.stream {
        VP8 =>
          trace = Some({
            segment_index: index,
            pts_ms: pkt.pts_ms,
            key: pkt.key,
            source: pkt.source,
            alpha: None,
          })
        Alpha =>
          if trace is Some(color) {
            trace = Some({ ..color, alpha: Some(pkt.source), })
          }
        Opus => ()
      }
    }
    return trace
  }
  None
}
