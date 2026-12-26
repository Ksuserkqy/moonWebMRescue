///|
/// Chrome's VP8 alpha profile carries one BlockMore with BlockAddID=1.
/// Check every nested boundary before handing any bytes to the frame parser.
fn alpha_data(b : Bytes, additions : Element) -> Element? {
  guard element(b, additions.payload, additions.end) is Some(more) &&
    more.id == 0xa6 &&
    more.end == additions.end else {
    return None
  }
  let mut id = false
  let mut data = None
  guard more.children(b, fn(child) {
      match child.id {
        0xee => {
          guard !id && child.uint(b) == Some(1) else { return false }
          id = true
        }
        0xa5 => {
          guard data is None else { return false }
          data = Some(child)
        }
        _ => return false
      }
      true
    }) &&
    id else {
    return None
  }
  data
}

///|
/// This is deliberately limited to the observed Chrome muxer layout. Its
/// non-key blocks carry the previous absolute PTS as an unsigned value.
/// Extract paired elements. The Cluster parser checks both VP8 tags before
/// admitting a pair. The packet iterator only revisits admitted Clusters.
fn alpha_block(
  b : Bytes,
  group : Element,
  video : Video,
  previous : Int32,
) -> (Element, Bool, Element)? {
  guard video.alpha_mode else { return None }
  let mut color = None
  let mut alpha = None
  let mut reference = false
  guard group.children(b, fn(child) {
      match child.id {
        0xa1 => {
          guard color is None else { return false }
          color = Some(child)
        }
        0x75a1 => {
          guard alpha is None && alpha_data(b, child) is Some(data) else {
            return false
          }
          alpha = Some(data)
        }
        0xfb => {
          guard !reference && child.uint(b) == Some(previous) else {
            return false
          }
          reference = true
        }
        _ => return false
      }
      true
    }) &&
    color is Some(block) &&
    alpha is Some(plane) else {
    return None
  }
  Some((block, !reference, plane))
}
