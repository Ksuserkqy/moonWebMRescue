///|
/// 解短 VINT。明确拒绝保留的未知长度及超出当前片段的元素。
fn body(b : Bytes, pos : Int32, limit : Int32) -> (Int32, Int32)? {
  guard pos < limit else { return None }
  let byte = b[pos].to_int()
  let (width, mask) = if byte >= 128 {
    (1, 127)
  } else if byte >= 64 {
    (2, 63)
  } else if byte >= 32 {
    (3, 31)
  } else {
    return None
  }
  let start = pos + width
  guard start <= limit else { return None }
  let mut n = byte & mask
  for j in 1..<width {
    n = n * 256 + b[pos + j].to_int()
  }
  if n == (1 << (7 * width)) - 1 || n > limit - start {
    return None
  }
  Some((start, start + n))
}

///|
struct Group {
  start : Int32
  end : Int32
  ms : Int32
  frames : Int32
}

///|
/// 先验证时间码，再核对每块边界、首帧标记与 VP8 帧头。
fn parse_group(b : Bytes, start : Int32) -> Group? {
  guard body(b, start + 4, b.length()) is Some((base, end)) else { return None }
  guard base < end && b[base] == 0xe7 else { return None }
  guard body(b, base + 1, end) is Some((t0, t1)) else { return None }
  guard t1 > t0 && t1 - t0 <= 3 else { return None }
  let mut ms = 0
  for j in t0..<t1 {
    ms = ms * 256 + b[j].to_int()
  }
  let mut p = t1
  let mut frames = 0
  while p < end {
    guard b[p] == 0xa3 else { return None }
    guard body(b, p + 1, end) is Some((a, z)) else { return None }
    guard z - a >= 5 && b[a] == 0x81 && (b[a + 3].to_int() & 6) == 0 else {
      return None
    }
    if frames == 0 {
      guard z - a >= 14 &&
        b[a + 1] == 0 &&
        b[a + 2] == 0 &&
        b[a + 3].to_int() >= 128 &&
        (b[a + 4].to_int() & 1) == 0 &&
        b[a + 7:a + 10].equal_to_bytes(b"\x9d\x01\x2a") else {
        return None
      }
    }
    frames += 1
    p = z
  }
  if frames == 0 {
    return None
  }
  Some({ start, end, ms, frames, })
}

///|
fn groups(b : Bytes) -> Array[Group] {
  let valid = []
  let mut pos = 0
  while pos < b.length() {
    guard b[pos:].find(b"\x1f\x43\xb6\x75") is Some(delta) else { break }
    let start = pos + delta
    match parse_group(b, start) {
      Some(g) => {
        valid.push(g)
        pos = g.end
      }
      None => pos = start + 1
    }
  }
  valid
}
