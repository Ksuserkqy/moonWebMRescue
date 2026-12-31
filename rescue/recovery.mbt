///|
/// Half-open byte range. Both offsets are local to their respective chunks.
#derive(Eq, ToJson)
pub struct Source {
  first_chunk : Int32
  first_offset : Int32
  last_chunk : Int32
  end_offset : Int32
  bytes : Int32
}

///|
/// Continuation Clusters can start with delta video or, on dual tracks, audio.
/// Every Segment starts at a video keyframe. A "prefix" ends at a complete
/// block inside an interrupted live Cluster. last_ms is the final
/// packet timestamp, never the duration or the exclusive end of playback.
#derive(Eq, ToJson)
pub struct Cluster {
  source : Source
  start_ms : Int32
  last_ms : Int32
  frames : Int32
  boundary : String
  alpha : Bool
  audio_packets : Int32
  starts_with_keyframe : Bool
}

///|
/// Consecutive accepted Clusters in a single uninterrupted input range.
#derive(Eq, ToJson)
pub struct Segment {
  audio : AudioWindow?
  onset : TrackStart?
  source : Source
  start_ms : Int32
  last_ms : Int32
  frames : Int32
  clusters : Array[Cluster]
}

///|
/// Observed, discarded bytes. A missing file has no observed byte range.
#derive(Eq, ToJson)
pub struct Discard {
  source : Source
  reason : String
}

///|
/// Adjacent retained Opus packet timestamps across a decoder restart.
/// Their difference is not a duration of lost media.
#derive(Eq, ToJson)
pub struct Discontinuity {
  reason : String
  before_ms : Int32
  after_ms : Int32
}

///|
/// Bounds are absent when the recording supplies no timestamp evidence.
#derive(Eq, ToJson)
pub struct Gap {
  discontinuity : Discontinuity?
  start_ms : Int32?
  resume_ms : Int32?
  missing : Array[Int32]
  mismatched : Array[Int32]
  discarded : Array[Discard]
}

///|
/// Structural evidence only. No media decoder is used in this library.
#derive(Eq, ToJson)
pub struct Report {
  integrity : Integrity?
  keep_prefix : Bool
  error : String?
  video : Video?
  audio : Audio?
  header : Source?
  missing : Array[Int32]
  segments : Array[Segment]
  gaps : Array[Gap]
}

///|
/// The validated byte views are kept separate from editable report arrays.
pub struct Recovery {
  report : Report
  priv init : Bytes
  priv media : Array[Media]
}

///|
/// Write header, then media, using only each view's byte range. Holding a
/// view keeps its backing bytes alive. Neither view depends on report arrays.
pub struct OutputParts {
  header : BytesView
  media : BytesView
}

///|
/// Borrow one validated output without allocating a contiguous file.
pub fn Recovery::output_parts(self : Recovery, index : Int32) -> OutputParts? {
  guard self.media.get(index) is Some(span) else { return None }
  Some({ header: self.init[:], media: span.run.data[span.start:span.end], })
}

///|
/// Materialize a zero-based output on request. Never writes to the filesystem.
pub fn Recovery::output(self : Recovery, index : Int32) -> Bytes? {
  guard self.output_parts(index) is Some(parts) else { return None }
  let out = @buffer.Buffer(
    capacity=parts.header.length() + parts.media.length(),
  )
  out.write_bytesview(parts.header)
  out.write_bytesview(parts.media)
  Some(out.to_bytes())
}

///|
/// One entry per Cluster with video. A continuation needs the decoder
/// state of a preceding Cluster, even across audio-only Clusters.
priv struct VideoAnchor {
  last_ms : Int32
  start : Int32
  decode_start : Int32
}

///|
/// Keep run offsets and a sparse index independent of public report arrays.
priv struct Media {
  run : Run
  start : Int32
  end : Int32
  start_ms : Int32
  last_ms : Int32
  anchors : Array[VideoAnchor]
}

///|
priv struct Run {
  data : Bytes
  first : Int32
  ends : Array[Int32]
}

///|
/// Find the chunk containing a byte and the run-relative start of that chunk.
fn chunk_at(ends : Array[Int32], offset : Int32) -> (Int32, Int32) {
  let i = match ends.binary_search(offset) {
    Ok(j) => j + 1
    Err(j) => j
  }
  (i, if i == 0 { 0 } else { ends[i - 1] })
}

///|
fn Run::locate(self : Run, offset : Int32) -> (Int32, Int32) {
  let (i, start) = chunk_at(self.ends, offset)
  (self.first + i, offset - start)
}

///|
fn Run::source(self : Run, start : Int32, end : Int32) -> Source {
  let (first_chunk, first_offset) = self.locate(start)
  let (last_chunk, last_offset) = self.locate(end - 1)
  {
    first_chunk,
    first_offset,
    last_chunk,
    end_offset: last_offset + 1,
    bytes: end - start,
  }
}

///|
/// On JS, Buffer::to_bytes copies the entire mutable staging array. Fill
/// immutable bytes directly instead. Cache the current chunk so we consult
/// the same boundary index as source lookup only when leaving its range.
#cfg(target="js")
fn merge_chunks(
  chunks : Array[Bytes],
  first : Int32,
  ends : Array[Int32],
  total : Int32,
) -> Bytes {
  let mut part = chunks[first]
  let mut start = 0
  Bytes::makei(total, i => {
    if i < start || i >= start + part.length() {
      let (slot, from) = chunk_at(ends, i)
      part = chunks[first + slot]
      start = from
    }
    part[i - start]
  })
}

///|
/// Keep bulk writes for the other backends.
#cfg(not(target="js"))
fn merge_chunks(
  chunks : Array[Bytes],
  first : Int32,
  ends : Array[Int32],
  total : Int32,
) -> Bytes {
  let buf = @buffer.Buffer(capacity=total)
  for i in first..<(first + ends.length()) {
    buf.write_bytesview(chunks[i][:])
  }
  buf.to_bytes()
}

///|
fn join_run(chunks : Array[Bytes], first : Int32, base : Int32) -> Run {
  let ends = []
  let mut total = 0
  for i in first..<chunks.length() {
    if chunks[i].is_empty() {
      break
    }
    total += chunks[i].length()
    ends.push(total)
  }
  let data = if ends.length() == 1 {
    chunks[first]
  } else {
    merge_chunks(chunks, first, ends, total)
  }
  { data, first: base + first, ends, }
}

///|
/// Rejected, unanchored candidates can overlap. Charge all traversals to the
/// same capture, including attempts from runs on the far side of a gap.
priv struct Budget {
  mut children : Int32
  mut spans : Int32
  mut discards : Int32
}

///|
fn Budget::visit(self : Budget) -> Bool {
  self.children -= 1
  self.children >= 0
}

///|
priv struct Scan {
  budget : Budget
  keep_prefix : Bool
  segments : Array[Segment]
  media : Array[Media]
  gaps : Array[Gap]
  mut missing : Array[Int32]
  mut discarded : Array[Discard]
  mut start_ms : Int32?
  mut previous : Int32
}

///|
fn Scan::finish_gap(
  self : Scan,
  resume_ms : Int32?,
  discontinuity~ : Discontinuity? = None,
) -> Unit {
  guard discontinuity is Some(_) ||
    !self.missing.is_empty() ||
    !self.discarded.is_empty() else {
    return
  }
  let start_ms = match (self.start_ms, resume_ms) {
    (Some(t), Some(next)) if t >= next => None
    _ => self.start_ms
  }
  self.gaps.push({
    discontinuity,
    start_ms,
    resume_ms,
    missing: self.missing,
    mismatched: [],
    discarded: self.discarded,
  })
  self.start_ms = None
  self.missing = []
  self.discarded = []
}

///|
fn Scan::limit(self : Scan) -> String? {
  if self.budget.discards < 0 || self.budget.spans < 0 {
    Some("report_limit")
  } else if self.segments.length() > 1024 {
    Some("output_limit")
  } else {
    None
  }
}

///|
/// The caller has already identified a top-level Void or Segment metadata
/// element. No byte inside its body can be a new media candidate.
fn metadata_end(b : Bytes, pos : Int32) -> Result[Int32, String] {
  let p = pos + (if b[pos] == 0xec { 1 } else { 4 })
  if p < b.length() && b[p] == 0 {
    return Err("invalid_metadata_size")
  }
  guard read_size(b, p, b.length()) is Some(size) else {
    return Err("truncated_metadata")
  }
  guard size.value is Some(_) else { return Err("invalid_metadata_size") }
  guard size.end(b.length()) is Some(end) else {
    return Err("truncated_metadata")
  }
  Ok(end)
}

///|
fn Scan::scan(
  self : Scan,
  run : Run,
  offset : Int32,
  video : Video,
  audio : Audio?,
  at_eof : Bool,
) -> String? {
  let b = run.data
  let mut pos = offset
  let mut anchored = offset != 0
  let mut clusters : Array[Cluster] = []
  let mut anchors : Array[VideoAnchor] = []
  let mut begin = offset
  let mut frames = 0
  let mut progress : AVProgress? = None
  let mut before = self.previous
  // Publish a clock boundary only after the new segment proves it has
  // an independent keyframe and a complete Opus warmup.
  let mut clock_from : Int32? = None
  fn finish(end : Int32) -> Unit {
    let source = run.source(begin, end)
    let window = match progress {
      None => None
      Some(av) => av.window()
    }
    if progress is Some(_) && window is None {
      self.budget.discards -= 1
      self.discarded.push({ source, reason: "insufficient_av_warmup", })
      self.previous = before
    } else {
      let start_ms = progress
        .map(s => s.first_video)
        .unwrap_or(clusters[0].start_ms)
      let last_ms = progress.map(s => s.last_video).unwrap_or(self.previous)
      let discontinuity : Discontinuity? = match (clock_from, window) {
        (Some(t), Some(sound)) =>
          Some({
            reason: "audio_discontinuity",
            before_ms: t,
            after_ms: sound.start_ms,
          })
        _ => None
      }
      self.finish_gap(Some(start_ms), discontinuity~)
      let media : Media = {
        run,
        start: begin,
        end,
        start_ms,
        last_ms,
        anchors,
      }
      self.segments.push({
        onset: window.bind(a => media.track_start(video, a)),
        source,
        start_ms,
        last_ms,
        frames,
        clusters,
        audio: window,
      })
      self.media.push(media)
    }
    clock_from = None
    progress = None
    clusters = []
    anchors = []
    frames = 0
  }
  fn discard(to : Int32, rejection : Rejection) -> Unit {
    self.budget.discards -= 1
    if !clusters.is_empty() {
      finish(pos)
    }
    if self.discarded.is_empty() &&
      self.missing.is_empty() &&
      anchored &&
      rejection.ms is Some(ms) &&
      ms > self.previous {
      self.start_ms = Some(ms)
    }
    self.discarded.push({
      source: run.source(pos, to),
      reason: rejection.reason,
    })
    pos = to
  }
  while pos < b.length() {
    self.budget.spans -= 1
    if self.limit() is Some(reason) {
      return Some(reason)
    }
    if !b[pos:].has_prefix(cluster_id) {
      // A damaged metadata envelope owns the rest of this run. Never
      // resynchronize inside it, even if its payload resembles a Cluster.
      if anchored && (b[pos] == 0xec || segment_metadata(b, pos)) {
        match metadata_end(b, pos) {
          Ok(end) => {
            if !clusters.is_empty() {
              finish(pos)
            }
            pos = end
          }
          Err(reason) => discard(b.length(), { reason, ms: None, })
        }
        continue
      }
      let to = match b[pos:].find(cluster_id) {
        None => b.length()
        Some(delta) => pos + delta
      }
      discard(to, { reason: "unframed_bytes", ms: None, })
      anchored = false
      continue
    }
    // Only the active segment owns decoder history. Anchored boundaries
    // and self.previous survive some rejections and cannot establish it.
    let can_continue = !clusters.is_empty() &&
      !clusters[clusters.length() - 1].alpha
    // Only the first run has a nonzero header offset. After a gap, a
    // rejected Cluster or metadata we cannot infer a recorder startup.
    let opening = offset > 0 &&
      (pos == offset || (!clusters.is_empty() && begin == offset))
    fn read_group(
      from_header : Bool,
      history : AVProgress?,
    ) -> (Int32, Result[Group, Rejection]) {
      candidate(
        b,
        pos,
        video,
        audio,
        history,
        from_header,
        self.previous,
        can_continue && (audio is None || history is Some(_)),
        anchored,
        at_eof,
        self.keep_prefix,
        self.budget,
      )
    }
    let attempt = read_group(opening, progress)
    // A provisional opening must not swallow a later independent keyframe.
    // Retry once as a fresh segment within this iteration. Both attempts
    // share a budget, and the outer scanner always advances.
    let (next, result) = if opening &&
      attempt.1 is Err(_) &&
      self.budget.children >= 0 &&
      progress is Some(av) &&
      av.first_video == 0 &&
      (av.first_audio < 0 || av.first_audio > 180) &&
      av.window() is None {
      finish(pos)
      read_group(false, None)
    } else if anchored &&
      self.budget.children >= 0 &&
      progress is Some(av) &&
      av.window() is Some(_) &&
      attempt.1 is Err(rejection) &&
      (
        rejection.reason == "audio_discontinuity" ||
        rejection.reason == "av_skew"
      ) {
      // A missing audio-only Cluster can leave a valid video keyframe
      // exactly at this boundary. Parse the entire candidate again, with
      // no references and no delayed-start exception. Keep the high-water
      // timestamp, and do not turn overlapping audio into a restart.
      let fresh = read_group(false, None)
      // A video-only first Cluster gives a lower bound on the next
      // Opus PTS. We still wait for the actual packets before reporting it.
      if fresh.1 is Ok(g) &&
        g.progress is Some(next_av) &&
        next_av.first_audio.max(g.ms) - av.last_audio > max_opus_step_ms {
        finish(pos)
        clock_from = Some(av.last_audio)
        fresh
      } else {
        attempt
      }
    } else {
      attempt
    }
    if self.budget.children < 0 {
      return Some("scan_limit")
    }
    match result {
      Ok(g) => {
        if clusters.is_empty() {
          before = self.previous
          begin = g.start
        }
        clusters.push({
          source: run.source(g.start, g.end),
          start_ms: g.ms,
          last_ms: g.last_ms,
          frames: g.frames,
          boundary: g.boundary,
          alpha: g.alpha,
          audio_packets: g.audio_packets,
          starts_with_keyframe: g.starts_with_keyframe,
        })
        if g.frames > 0 {
          let decode_start = if g.starts_with_keyframe || anchors.is_empty() {
            g.start
          } else {
            anchors[anchors.length() - 1].decode_start
          }
          anchors.push({
            last_ms: g.progress.map(s => s.last_video).unwrap_or(g.last_ms),
            start: g.start,
            decode_start,
          })
        }
        progress = g.progress
        frames += g.frames
        self.previous = g.last_ms
        pos = g.end
        if pos < next {
          discard(next, { reason: "incomplete_tail", ms: None, })
        }
        anchored = true
      }
      Err(rejection) => {
        let bounded = next > pos + 1
        discard(next, rejection)
        anchored = anchored && bounded
      }
    }
  }
  if !clusters.is_empty() {
    finish(pos)
  }
  self.limit()
}

///|
/// Inspect ordered chunks; use empty bytes for each missing or empty file.
/// The first slot must contain the start of the EBML header. base is the
/// original sequence number of that slot. Limits apply to the entire capture.
/// keep_prefix also retains complete blocks before a cut in an anchored,
/// unknown-sized Cluster. Recovered prefixes are explicit in Cluster.boundary.
pub fn recover(
  chunks : Array[Bytes],
  base~ : Int32 = 0,
  keep_prefix~ : Bool = false,
) -> Recovery {
  let missing = []
  fn fail(reason : String) -> Recovery {
    {
      init: b"",
      media: [],
      report: {
        integrity: None,
        keep_prefix,
        error: Some(reason),
        video: None,
        audio: None,
        header: None,
        missing,
        segments: [],
        gaps: [],
      },
    }
  }
  guard base >= 0 &&
    chunks.length() <= 65536 &&
    base <= 0x7fffffff - chunks.length() else {
    return fail("invalid_range")
  }
  let mut available = 0
  for i, chunk in chunks {
    if chunk.is_empty() {
      missing.push(base + i)
    }
    guard chunk.length() <= 268435456 - available else {
      return fail("input_too_large")
    }
    available += chunk.length()
  }
  guard !chunks.is_empty() && !chunks[0].is_empty() else {
    return fail("missing_header")
  }
  let first = join_run(chunks, 0, base)
  let header = match parse_header(first.data, available) {
    Ok(value) => value
    Err(reason) => return fail(reason)
  }
  let scan : Scan = {
    budget: {
      children: (available + 1024).min(4194304),
      spans: 32768,
      discards: 4096,
    },
    keep_prefix,
    segments: [],
    media: [],
    gaps: [],
    missing: [],
    discarded: [],
    start_ms: None,
    previous: -1,
  }
  let mut index = first.ends.length()
  if scan.scan(
      first,
      header.end,
      header.video,
      header.audio,
      index == chunks.length(),
    )
    is Some(reason) {
    return fail(reason)
  }
  while index < chunks.length() {
    if chunks[index].is_empty() {
      scan.missing.push(base + index)
      index += 1
    } else {
      let run = join_run(chunks, index, base)
      index += run.ends.length()
      if scan.scan(run, 0, header.video, header.audio, index == chunks.length())
        is Some(reason) {
        return fail(reason)
      }
    }
  }
  // A copied header is repeated once per output. Bound that expansion
  // independently of media, which is always a subset of the input.
  if header.init.length().to_int64() * scan.media.length().to_int64() >
    67108864L {
    return fail("output_limit")
  }
  scan.finish_gap(None)
  let error = if scan.segments.is_empty() { Some("no_keyframe") } else { None }
  {
    init: header.init,
    media: scan.media,
    report: {
      integrity: None,
      keep_prefix,
      error,
      video: Some(header.video),
      audio: header.audio,
      header: Some(first.source(0, header.end)),
      missing,
      segments: scan.segments,
      gaps: scan.gaps,
    },
  }
}
