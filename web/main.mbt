///|
/// Pass an array of Uint8Arrays to the same library used by the CLI. Keep
/// validated media in the worker; only the requested output crosses back.
extern "js" fn register(
  manifest : (String) -> String,
  numbered : (FixedArray[String], Int32, Int32) -> String,
  inspect : (FixedArray[Bytes], Bool, FixedArray[String]) -> String,
  repair : (
    FixedArray[Bytes],
    Bool,
    FixedArray[String],
    FixedArray[Bytes],
    FixedArray[String],
    String,
  ) -> String,
  profile : (FixedArray[Bytes], FixedArray[String]) -> String,
  output : (Int32, (Bytes, Int32, Int32) -> Unit) -> Bool,
  archive : (Bytes, (Bytes, Int32, Int32) -> Unit) -> Bool,
  trace : (Int32) -> String,
  neighbors : (Int32) -> String,
  picture : (Int32, (String, Int32, Bool, Bytes, Int32, Int32) -> Bool) -> Bool,
  begin : (Int32) -> Bool,
  next : ((String, Int32, Bool, Bytes, Int32, Int32) -> Unit) -> Bool,
) -> Unit =
  #| (manifest, numbered, inspect, repair, profile, output, archive, trace, neighbors, picture, begin, next) => { globalThis.webmRescue = { manifest, numbered, inspect, repair, profile, output, archive, trace, neighbors, picture, begin, next }; }

///|
fn failure(code : String) -> String {
  let result : Json = { "error": @json.to_json(code) }
  result.stringify()
}

///|
/// A worker owns exactly one capture. Keep the parsed manifest so the
/// expected digests never have to cross back into the page.
fn main {
  let mut manifest : @rescue.Manifest? = None
  let mut current : @rescue.Recovery? = None
  let mut cursor : Iter[@rescue.Packet]? = None
  fn prepare(m : @rescue.Manifest) -> String {
    manifest = Some(m)
    let names = Array::makei(m.expected_count, i => m.filename(i).unwrap())
    let result : Json = {
      "checksums": @json.to_json(m.sha256 is Some(_)),
      "directory": @json.to_json(m.directory),
      "names": @json.to_json(names),
    }
    result.stringify()
  }
  register(
    fn(text) {
      match @rescue.parse_manifest(text) {
        Err(reason) => failure(reason)
        Ok(m) => prepare(m)
      }
    },
    fn(raw, first, last) {
      let series = match
        @rescue.inspect_filenames(Array::from_fixed_array(raw)) {
        Err(reason) => return failure(reason)
        Ok(info) => info
      }
      if first == -1 && last == -1 {
        let result : Json = { "series": @json.to_json(series) }
        return result.stringify()
      }
      match series.manifest(first, last) {
        Err(reason) => failure(reason)
        Ok(m) => prepare(m)
      }
    },
    fn(raw, keep_prefix, digests) {
      cursor = None
      current = None
      let chunks = Array::from_fixed_array(raw)
      let plan = match manifest {
        None => @rescue.recover(chunks, keep_prefix~)
        Some(m) => {
          let observed = if digests.length() > 0 {
            Some(Array::from_fixed_array(digests))
          } else {
            None
          }
          match m.recover(chunks, observed~, keep_prefix~) {
            Err(reason) => return failure(reason)
            Ok(value) => value
          }
        }
      }
      current = Some(plan)
      let result : Json = { "report": @json.to_json(plan.report) }
      result.stringify()
    },
    // A demo supplies a separate build-time catalog. It must never become
    // the active manifest for normal simulations or local directories.
    fn(raw, keep_prefix, digests, copies, candidates, catalog) {
      let m = match manifest {
        Some(m) => m
        None =>
          match @rescue.parse_manifest(catalog) {
            Ok(m) => m
            Err(reason) => return failure(reason)
          }
      }
      match
        m.recover_with_backups(
          Array::from_fixed_array(raw),
          Array::from_fixed_array(digests),
          Array::from_fixed_array(copies),
          Array::from_fixed_array(candidates),
          keep_prefix~,
        ) {
        Err(reason) => failure(reason)
        Ok((plan, backup)) => {
          current = Some(plan)
          cursor = None
          let result : Json = {
            "report": @json.to_json(plan.report),
            "backup": @json.to_json(backup),
          }
          result.stringify()
        }
      }
    },
    // Read the original worker slots without changing the preview plan or
    // the decoder's packet cursor, even when a simulation is active.
    fn(raw, digests) {
      let chunks = Array::from_fixed_array(raw)
      let result = match manifest {
        None => @rescue.loss_profile(chunks)
        Some(m) => {
          let observed = if digests.length() > 0 {
            Some(Array::from_fixed_array(digests))
          } else {
            None
          }
          m.loss_profile(chunks, observed~)
        }
      }
      match result {
        Err(code) => failure(code)
        Ok(profile) => {
          let response : Json = {
            "schema_version": 1,
            "loss_profile": @json.to_json(profile),
          }
          response.stringify()
        }
      }
    },
    fn(i, emit) {
      guard current is Some(plan) && plan.output_parts(i) is Some(parts) else {
        return false
      }
      for view in [parts.header, parts.media] {
        emit(view.data(), view.start_offset(), view.length())
      }
      true
    },
    fn(summary, emit) {
      guard current is Some(plan) && plan.zip_parts(summary) is Some(parts) else {
        return false
      }
      for view in parts {
        emit(view.data(), view.start_offset(), view.length())
      }
      true
    },
    fn(ms) {
      current
      .bind(plan => plan.frame_at(ms))
      .map(@json.to_json)
      .unwrap_or(@json.null)
      .stringify()
    },
    fn(ms) {
      current
      .map(plan => @json.to_json(plan.frame_window(ms)))
      .unwrap_or(@json.null)
      .stringify()
    },
    // Keep frame inspection independent of the segment verification cursor.
    fn(ms, emit) {
      guard current is Some(plan) && plan.frame_packets(ms) is Some(packets) else {
        return false
      }
      for packet in packets {
        let data = packet.payload
        let kind = if packet.stream == @rescue.Alpha {
          "alpha"
        } else {
          "video"
        }
        guard emit(
          kind,
          packet.pts_ms,
          packet.key,
          data.data(),
          data.start_offset(),
          data.length(),
        ) else {
          return false
        }
      }
      true
    },
    fn(index) {
      cursor = current.bind(plan => plan.packets(index))
      cursor is Some(_)
    },
    fn(emit) {
      guard cursor is Some(packets) && packets.next() is Some(packet) else {
        return false
      }
      let stream = match packet.stream {
        VP8 => "video"
        Alpha => "alpha"
        Opus => "audio"
      }
      let data = packet.payload
      emit(
        stream,
        packet.pts_ms,
        packet.key,
        data.data(),
        data.start_offset(),
        data.length(),
      )
      true
    },
  )
}
