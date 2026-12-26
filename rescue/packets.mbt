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
pub struct Packet {
  stream : Stream
  pts_ms : Int32
  key : Bool
  media_offset : Int32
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
  let b = media.data()
  let start = media.start_offset()
  let end = start + media.length()
  let mut p = start
  let mut base = 0
  let mut previous = -1
  let mut pending : Packet? = None
  Some(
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
          guard alpha_block(b, item, video, previous)
            is Some((color, key, alpha)) else {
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
        payload: b[a + 4:block.end],
      })
    }),
  )
}
