///|
/// Structural results for one policy. No media or decoded pictures are retained.
#derive(Eq, ToJson)
pub struct LossResult {
  frames : Int32
  segments : Int32
  audio_packets : Int32
  error : String?
}

///|
/// Absolute sequence number and the results of withholding just this slot.
#derive(Eq, ToJson)
pub struct LossTrial {
  chunk : Int32
  whole : LossResult
  prefix : LossResult
}

///|
/// Baselines use the supplied slots, including any gaps they already contain.
#derive(Eq, ToJson)
pub struct LossProfile {
  missing : Array[Int32]
  whole : LossResult
  prefix : LossResult
  trials : Array[LossTrial]
}

///|
fn loss_result(report : Report) -> LossResult {
  let mut frames = 0
  let mut audio_packets = 0
  for segment in report.segments {
    frames += segment.frames
    if segment.audio is Some(audio) {
      audio_packets += audio.packets
    }
  }
  {
    frames,
    segments: report.segments.length(),
    audio_packets,
    error: report.error,
  }
}

///|
/// Compare single additional losses in an ordered capture. Existing gaps stay
/// empty. At most 64 slots and 512 MiB of cumulative input across the two
/// baselines and all trials. Use Manifest::loss_profile for checksummed input.
pub fn loss_profile(
  chunks : Array[Bytes],
  base~ : Int32 = 0,
) -> Result[LossProfile, String] {
  profile_impl(chunks, base, None, None)
}

///|
/// Validate every supplied digest before simulating any additional losses.
/// A mismatched capture is rejected rather than silently changing the baseline.
pub fn Manifest::loss_profile(
  self : Manifest,
  chunks : Array[Bytes],
  observed~ : Array[String]? = None,
) -> Result[LossProfile, String] {
  profile_impl(chunks, self.sequence_base, Some(self), observed)
}

///|
fn profile_impl(
  chunks : Array[Bytes],
  base : Int32,
  manifest : Manifest?,
  observed : Array[String]?,
) -> Result[LossProfile, String] {
  guard chunks.length() <= 64 else { return Err("profile_limit") }
  let mut total = 0L
  let mut present = 0
  for data in chunks {
    total += data.length().to_int64()
    if !data.is_empty() {
      present += 1
    }
  }
  // Each present byte participates in one baseline and all but its own
  // trial, twice (one pass per policy). Account before merging any runs.
  guard total * present.to_int64() * 2L <= 536870912L else {
    return Err("profile_limit")
  }
  guard present >= 2 else { return Err("profile_needs_chunks") }
  let baseline = match manifest {
    Some(m) =>
      match m.recover(chunks, observed~) {
        Err(e) => return Err(e)
        Ok(plan) => plan.report
      }
    None => recover(chunks, base~).report
  }
  if baseline.integrity is Some(check) && !check.mismatched.is_empty() {
    return Err("profile_checksum_mismatch")
  }
  if baseline.error is Some(reason) && reason != "no_keyframe" {
    return Err(reason)
  }
  let slots = chunks.copy()
  fn measure(keep_prefix : Bool) -> LossResult {
    loss_result(recover(slots, base~, keep_prefix~).report)
  }
  let prefix = measure(true)
  if baseline.error is Some(code) && prefix.error is Some(_) {
    return Err(code)
  }
  let trials = []
  for i, data in chunks {
    if data.is_empty() {
      continue
    }
    slots[i] = b""
    trials.push({
      chunk: base + i,
      whole: measure(false),
      prefix: measure(true),
    })
    slots[i] = data
  }
  Ok({
    missing: baseline.missing,
    whole: loss_result(baseline),
    prefix,
    trials,
  })
}
