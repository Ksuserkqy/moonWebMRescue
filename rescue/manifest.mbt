///|
/// A numbered capture. The directory is relative to the manifest file.
/// One run of N characters denotes minimum zero-padding, not a maximum.
#derive(ToJson)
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
  decode_manifest(raw)
}

///|
/// Nested manifests follow the same rules as standalone files. Callers
/// parsing the outer document must reject duplicate keys before decoding.
pub impl @json.FromJson for Manifest with fn from_json(raw, path) {
  match decode_manifest(raw) {
    Ok(m) => m
    Err(reason) => raise path.error(reason)
  }
}

///|
fn decode_manifest(raw : Json) -> Result[Manifest, String] {
  guard raw is Object(fields) &&
    fields.get("mime") is Some(String(mime)) &&
    fields.get("directory") is Some(String(directory)) &&
    fields.get("pattern") is Some(String(pattern)) &&
    fields.get("sequence_base") is Some(base) &&
    fields.get("expected_count") is Some(count) else {
    return Err("invalid_manifest")
  }
  let sequence_base : Int32 = @json.from_json(base) catch {
    _ => return Err("invalid_manifest")
  }
  let expected_count : Int32 = @json.from_json(count) catch {
    _ => return Err("invalid_manifest")
  }
  guard sequence_base >= 0 &&
    expected_count > 0 &&
    expected_count <= 65536 &&
    sequence_base <= 0x7fffffff - expected_count else {
    return Err("invalid_range")
  }
  guard safe_name(directory) &&
    safe_name(pattern) &&
    placeholder(pattern) is Some(_) else {
    return Err("invalid_path")
  }
  guard mime.length() <= 65536 else { return Err("manifest_too_large") }
  let format = mime.to_lower().replace_all(old=" ", new="")
  guard format == "video/webm" ||
    format == "video/webm;codecs=vp8" ||
    format == "video/webm;codecs=vp8,opus" else {
    return Err("unsupported_mime")
  }
  let sha256 = match fields.get("sha256") {
    None => None
    Some(Array(values)) if values.length() == expected_count => {
      let digests = []
      for value in values {
        guard value is String(s) && is_sha256(s) else {
          return Err("invalid_sha256")
        }
        digests.push(s)
      }
      Some(digests)
    }
    _ => return Err("invalid_sha256")
  }
  Ok({ mime, directory, pattern, sequence_base, expected_count, sha256, })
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
