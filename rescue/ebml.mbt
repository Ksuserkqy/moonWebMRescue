///|
/// An unknown size is distinct from a malformed encoding and from zero.
/// A size VINT has at most 56 data bits, even on the JS target.
priv struct Size {
  payload : Int32
  value : Int64?
}

///|
fn read_size(b : Bytes, pos : Int32, limit : Int32) -> Size? {
  guard pos >= 0 && pos < limit && limit <= b.length() else { return None }
  let first = b[pos].to_int()
  guard first != 0 else { return None }
  let mut width = 1
  let mut mask = 128
  while (first & mask) == 0 {
    width += 1
    mask = mask >> 1
  }
  guard width <= limit - pos else { return None }
  let mut size = (first & (mask - 1)).to_int64()
  for j in 1..<width {
    size = (size << 8) | b[pos + j].to_int().to_int64()
  }
  let value = if size == (1L << (7 * width)) - 1L { None } else { Some(size) }
  Some({ payload: pos + width, value, })
}

///|
fn Size::end(self : Size, limit : Int32) -> Int32? {
  guard self.value is Some(n) && n <= (limit - self.payload).to_int64() else {
    return None
  }
  Some(self.payload + n.to_int())
}

///|
priv struct Element {
  id : Int32
  start : Int32
  payload : Int32
  end : Int32
}

///|
/// Only finite children. A Segment or live Cluster has its own boundary rules.
fn element(b : Bytes, pos : Int32, limit : Int32) -> Element? {
  guard pos >= 0 && pos < limit && limit <= b.length() else { return None }
  let first = b[pos].to_int()
  let width = if first >= 128 {
    1
  } else if first >= 64 {
    2
  } else if first >= 32 {
    3
  } else if first >= 16 {
    4
  } else {
    return None
  }
  guard width < limit - pos else { return None }
  let mut id = first
  for i in 1..<width {
    id = id * 256 + b[pos + i].to_int()
  }
  guard read_size(b, pos + width, limit) is Some(size) &&
    size.end(limit) is Some(end) else {
    return None
  }
  Some({ id, start: pos, payload: size.payload, end, })
}

///|
fn Element::uint(self : Element, b : Bytes) -> Int32? {
  let n = self.end - self.payload
  guard n > 0 && n <= 8 else { return None }
  let mut value = 0
  for j in self.payload..<self.end {
    guard value <= 0x7fffff else { return None }
    value = value * 256 + b[j].to_int()
  }
  Some(value)
}

///|
fn Element::children(
  self : Element,
  b : Bytes,
  visit : (Element) -> Bool,
) -> Bool {
  let mut p = self.payload
  while p < self.end {
    guard element(b, p, self.end) is Some(child) && visit(child) else {
      return false
    }
    p = child.end
  }
  true
}
