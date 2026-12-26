///|
/// A numbered capture. The directory is relative to the manifest file.
/// One run of N characters denotes minimum zero-padding, not a maximum.
#derive(FromJson, ToJson)
pub struct Manifest {
  mime : String
  sequence_base : Int32
  expected_count : Int32
  directory : String
  pattern : String
  sha256 : Array[String]?
}

///|
fn safe_name(name : String) -> Bool {
  name.length() > 0 &&
  name.length() <= 200 &&
  name != ".." &&
  !name.contains_any(chars="/\\:\u0000")
}

///|
fn placeholder(pattern : String) -> (Int32, Int32)? {
  guard pattern.find("N") is Some(start) else { return None }
  let mut end = start + 1
  while end < pattern.length() && pattern[end] == 'N' {
    end += 1
  }
  guard end - start <= 10 && !pattern[end:].contains("N") else { return None }
  Some((start, end))
}

///|
/// Reject ambiguous names, duplicate keys, invalid counts and path traversal.
pub fn parse_manifest(text : String) -> Result[Manifest, String] {
  guard text.length() <= 65536 else { return Err("manifest_too_large") }
  let raw = @json.parse(text, reject_duplicate_keys=true) catch {
    _ => return Err("invalid_manifest")
  }
  if raw is Object(fields) && fields.get("sha256") is Some(Null) {
    return Err("invalid_sha256")
  }
  let m : Manifest = @json.from_json(raw) catch {
    _ => return Err("invalid_manifest")
  }
  guard m.sequence_base >= 0 &&
    m.expected_count > 0 &&
    m.expected_count <= 65536 &&
    m.sequence_base <= 0x7fffffff - m.expected_count else {
    return Err("invalid_range")
  }
  guard safe_name(m.directory) &&
    safe_name(m.pattern) &&
    placeholder(m.pattern) is Some(_) else {
    return Err("invalid_path")
  }
  let mime = m.mime.to_lower().replace_all(old=" ", new="")
  guard mime == "video/webm" ||
    mime == "video/webm;codecs=vp8" ||
    mime == "video/webm;codecs=vp8,opus" else {
    return Err("unsupported_mime")
  }
  if m.sha256 is Some(values) {
    guard values.length() == m.expected_count && values.iter().all(is_sha256) else {
      return Err("invalid_sha256")
    }
  }
  Ok(m)
}

///|
/// Resolve a zero-based slot to a file name within the chosen directory.
pub fn Manifest::filename(self : Manifest, slot : Int32) -> String? {
  guard slot >= 0 &&
    slot < self.expected_count &&
    placeholder(self.pattern) is Some((start, end)) else {
    return None
  }
  let n = (self.sequence_base + slot).to_string().pad_start(end - start, '0')
  Some(self.pattern[:start].to_owned() + n + self.pattern[end:].to_owned())
}
