///|
/// A verified match for an absolute chunk number. candidate_index is the
/// zero-based position in the supplied backup list. replaced distinguishes
/// a rejected primary copy (true) from a missing or empty slot (false).
#derive(Eq, ToJson)
pub struct BackupFill {
  chunk : Int32
  candidate_index : Int32
  replaced : Bool
}

///|
/// A repair proposal in original sequence order. used counts distinct backup
/// files, not filled slots. No paths, payloads or digests enter this report.
#derive(Eq, ToJson)
pub struct BackupPlan {
  fills : Array[BackupFill]
  candidates : Int32
  used : Int32
  unresolved : Array[Int32]
}

///|
/// Match host-computed SHA-256 hex digests to a separately trusted manifest.
/// observed has one entry per original slot. candidates may be unordered.
/// Use "" only for missing or empty files. Healthy slots always win. If
/// several backups match, the first can serve every slot with that digest.
/// A match does not authenticate the manifest or establish decodability.
pub fn Manifest::match_backups(
  self : Manifest,
  observed : Array[String],
  candidates : Array[String],
) -> Result[BackupPlan, String] {
  let count = self.expected_count
  let base = self.sequence_base
  guard count > 0 && count <= 65536 && base >= 0 && base <= 0x7fffffff - count else {
    return Err("invalid_range")
  }
  guard self.sha256 is Some(expected) else { return Err("sha256_required") }
  guard expected.length() == count && expected.iter().all(is_sha256) else {
    return Err("invalid_sha256")
  }
  guard observed.length() == count else { return Err("slot_count") }
  guard candidates.length() <= 65536 else { return Err("backup_limit") }
  let by_hash : Map[String, Int32] = Map([])
  for i, digest in candidates {
    if digest.is_empty() {
      continue
    }
    guard is_sha256(digest) else { return Err("invalid_observation") }
    let key = digest.to_lower()
    if by_hash.get(key) is None {
      by_hash[key] = i
    }
  }
  let fills = []
  let unresolved = []
  let selected = FixedArray::make(candidates.length(), false)
  let mut used = 0
  for i, digest in observed {
    let target = expected[i].to_lower()
    if !digest.is_empty() {
      guard is_sha256(digest) else { return Err("invalid_observation") }
      if digest.to_lower() == target {
        continue
      }
    }
    guard by_hash.get(target) is Some(index) else {
      unresolved.push(base + i)
      continue
    }
    fills.push({
      chunk: base + i,
      candidate_index: index,
      replaced: !digest.is_empty(),
    })
    if !selected[index] {
      selected[index] = true
      used += 1
    }
  }
  Ok({ fills, candidates: candidates.length(), used, unresolved, })
}

///|
/// Supply bytes and their actual host-computed digests in corresponding
/// order. The library validates digest format and empty slots but does not
/// hash bytes. Both inputs together and the repaired sequence independently
/// fit the 256 MiB input budget. The original arrays remain untouched.
pub fn Manifest::recover_with_backups(
  self : Manifest,
  chunks : Array[Bytes],
  observed : Array[String],
  backups : Array[Bytes],
  candidates : Array[String],
  keep_prefix~ : Bool = false,
) -> Result[(Recovery, BackupPlan), String] {
  guard chunks.length() == self.expected_count else { return Err("slot_count") }
  guard backups.length() == candidates.length() else {
    return Err("backup_count")
  }
  let plan = match self.match_backups(observed, candidates) {
    Err(reason) => return Err(reason)
    Ok(plan) => plan
  }
  let mut remaining = 268435456
  for pair in [(chunks, observed), (backups, candidates)] {
    let (files, digests) = pair
    for i, data in files {
      guard data.is_empty() == digests[i].is_empty() else {
        return Err("invalid_observation")
      }
      guard data.length() <= remaining else { return Err("input_too_large") }
      remaining -= data.length()
    }
  }
  let slots = chunks.copy()
  let actual = observed.copy()
  for fill in plan.fills {
    let i = fill.chunk - self.sequence_base
    slots[i] = backups[fill.candidate_index]
    actual[i] = candidates[fill.candidate_index]
  }
  // Recheck the expanded byte budget and isolate unresolved mismatches
  // through the same manifest path as an ordinary single-source recovery.
  match self.recover(slots, observed=Some(actual), keep_prefix~) {
    Err(reason) => Err(reason)
    Ok(result) => Ok((result, plan))
  }
}
