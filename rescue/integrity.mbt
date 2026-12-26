///|
/// This is a comparison against an optional, separately trusted manifest.
/// Matching does not attest to the origin of the manifest or decoder success.
#derive(Eq, ToJson)
pub struct Integrity {
  checked : Int32
  mismatched : Array[Int32]
}

///|
fn is_sha256(s : String) -> Bool {
  s.length() == 64 &&
  s.iter().all(c => c is ('0'..<='9' | 'a'..<='f' | 'A'..<='F'))
}

///|
/// Attach one platform digest per original slot, before transfer or damage.
/// Existing checksums are never refreshed from a potentially damaged copy.
pub fn Manifest::with_sha256(
  self : Manifest,
  digests : Array[String],
) -> Result[Manifest, String] {
  guard self.sha256 is None else { return Err("already_checksummed") }
  guard digests.length() == self.expected_count && digests.iter().all(is_sha256) else {
    return Err("invalid_sha256")
  }
  Ok({ ..self, sha256: Some(digests.copy()), })
}

///|
/// Recover numbered slots. When a manifest supplies expected SHA-256 values,
/// pass platform-computed hex digests for exactly those slots (empty strings
/// for holes). A mismatched chunk is a hard boundary, never parser input.
pub fn Manifest::recover(
  self : Manifest,
  chunks : Array[Bytes],
  observed~ : Array[String]? = None,
  keep_prefix~ : Bool = false,
) -> Result[Recovery, String] {
  let base = self.sequence_base
  guard chunks.length() == self.expected_count else { return Err("slot_count") }
  guard self.sha256 is Some(expected) else {
    guard observed is None else { return Err("unexpected_sha256") }
    return Ok(recover(chunks, base~, keep_prefix~))
  }
  guard observed is Some(actual) && actual.length() == chunks.length() else {
    return Err("sha256_required")
  }
  // Public arrays may have been edited after parsing. Validate before indexing.
  guard expected.length() == chunks.length() && expected.iter().all(is_sha256) else {
    return Err("invalid_sha256")
  }
  let filtered = chunks.copy()
  let missing = []
  let mismatched = []
  let mut remaining = 268435456
  for i, data in chunks {
    guard data.length() <= remaining else { return Err("input_too_large") }
    remaining -= data.length()
    if data.is_empty() {
      guard actual[i].is_empty() else { return Err("invalid_observation") }
      missing.push(base + i)
    } else {
      guard is_sha256(actual[i]) else { return Err("invalid_observation") }
      if actual[i].to_lower() != expected[i].to_lower() {
        mismatched.push(base + i)
        filtered[i] = b""
      }
    }
  }
  let plan = recover(filtered, base~, keep_prefix~)
  let result = plan.report
  let integrity = { checked: chunks.length() - missing.length(), mismatched, }
  let gaps = result.gaps.map(g => {
    let absent = g.missing.filter(i => chunks[i - base].is_empty())
    let rejected = g.missing.filter(i => !chunks[i - base].is_empty())
    { ..g, missing: absent, mismatched: rejected, }
  })
  let error = if result.error == Some("missing_header") &&
    mismatched.get(0) == Some(base) {
    Some("header_mismatch")
  } else {
    result.error
  }
  Ok({
    ..plan,
    report: { ..result, error, integrity: Some(integrity), missing, gaps, },
  })
}
