///|
/// Evidence from directory names only. The lowest and highest observed
/// slots are not the original start or end of the recording.
#derive(ToJson)
pub struct NumberedFiles {
  pattern : String
  lowest : Int32
  highest : Int32
  files : Int32
}

///|
/// The inclusive endpoints and the exclusive upper bound must fit in Int32.
fn valid_bounds(first : Int32, last : Int32) -> Bool {
  first >= 0 && first <= last && last < 0x7fffffff && last - first < 65536
}

///|
/// Recover (original sequence number, bytes) pairs in any arrival order.
/// Supply the original inclusive bounds, even if the endpoints were lost.
/// An absent or empty chunk creates a gap. Duplicate numbers, including
/// empty entries, are ambiguous. With trusted digests use Manifest::recover.
pub fn recover_numbered(
  chunks : Array[(Int32, Bytes)],
  first~ : Int32,
  last~ : Int32,
  keep_prefix~ : Bool = false,
) -> Result[Recovery, String] {
  guard valid_bounds(first, last) else { return Err("invalid_range") }
  let count = last - first + 1
  let slots = Array::make(count, b"")
  let seen = FixedArray::make(count, false)
  for entry in chunks {
    let (number, data) = entry
    guard number >= first && number <= last else {
      return Err("chunk_out_of_range")
    }
    let index = number - first
    guard !seen[index] else { return Err("duplicate_chunk") }
    seen[index] = true
    slots[index] = data
  }
  Ok(recover(slots, base=first, keep_prefix~))
}

///|
/// The host must supply the original inclusive bounds. Reject attempts
/// to shorten the range or to exceed the same limits as a capture.json.
pub fn NumberedFiles::manifest(
  self : NumberedFiles,
  first : Int32,
  last : Int32,
) -> Result[Manifest, String] {
  guard valid_bounds(first, last) &&
    first <= self.lowest &&
    last >= self.highest else {
    return Err("invalid_range")
  }
  Ok({
    mime: "video/webm",
    directory: ".",
    pattern: self.pattern,
    sequence_base: first,
    expected_count: last - first + 1,
    sha256: None,
  })
}

///|
/// Inspect plain root names without opening any files. Only .bin and .part
/// series are recognized. Never mix prefixes, aliases or padding rules.
/// A real capture.json always takes precedence, even if it is malformed.
pub fn inspect_filenames(
  names : Array[String],
) -> Result[NumberedFiles, String] {
  guard names.length() <= 65536 else { return Err("invalid_range") }
  if names.iter().any(name => name.to_lower() == "capture.json") {
    return Err("manifest_present")
  }
  let entries : Array[(Int32, String)] = []
  let mut lowest = 0x7fffffff
  let mut highest = 0
  let mut prefix = ""
  let mut suffix = ""
  let mut width = 1
  for name in names {
    guard name.rev_find(".") is Some(dot) else { continue }
    let ext = name[dot:].to_owned()
    guard ext.to_lower() is (".bin" | ".part") else { continue }
    guard safe_name(name) && !name.contains("N") && !name.has_prefix(".") else {
      return Err("ambiguous_series")
    }
    let mut start = dot
    while start > 0 && name[start - 1] >= '0' && name[start - 1] <= '9' {
      start -= 1
    }
    let digits = dot - start
    guard digits > 0 && digits <= 10 else { return Err("ambiguous_series") }
    let stem = name[:start].to_owned()
    if entries.is_empty() {
      prefix = stem
      suffix = ext
    } else if stem != prefix || ext != suffix {
      return Err("ambiguous_series")
    }
    let mut number = 0
    for i in start..<dot {
      let digit = name[i].to_int() - 48
      guard number <= (0x7ffffffe - digit) / 10 else {
        return Err("invalid_range")
      }
      number = number * 10 + digit
    }
    if name[start] == '0' {
      width = width.max(digits)
    }
    lowest = lowest.min(number)
    highest = highest.max(number)
    entries.push((number, name))
  }
  guard entries.length() >= 2 else { return Err("missing_manifest") }
  let series = {
    lowest,
    highest,
    pattern: prefix + "N".repeat(width) + suffix,
    files: entries.length(),
  }
  let observed = match series.manifest(lowest, highest) {
    Ok(m) => m
    Err(code) => return Err(code)
  }
  let seen = FixedArray::make(observed.expected_count, false)
  for entry in entries {
    let (number, name) = entry
    let index = number - lowest
    guard !seen[index] && observed.filename(index) == Some(name) else {
      return Err("ambiguous_series")
    }
    seen[index] = true
  }
  Ok(series)
}
