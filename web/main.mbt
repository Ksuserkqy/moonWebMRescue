///|
/// Pass an array of Uint8Arrays to the same library used by the CLI. Keep
/// validated media in the worker; only the requested output crosses back.
extern "js" fn register(
  manifest : (String) -> String,
  inspect : (FixedArray[Bytes], Bool, FixedArray[String]) -> String,
  output : (Int32, (Bytes, Int32, Int32) -> Unit) -> Bool,
  archive : (Bytes, (Bytes, Int32, Int32) -> Unit) -> Bool,
  trace : (Int32) -> String,
  begin : (Int32) -> Bool,
  next : ((String, Int32, Bool, Bytes, Int32, Int32) -> Unit) -> Bool,
) -> Unit =
  #| (manifest, inspect, output, archive, trace, begin, next) => { globalThis.webmRescue = { manifest, inspect, output, archive, trace, begin, next }; }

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
  register(
    fn(text) {
      let m = match @rescue.parse_manifest(text) {
        Err(reason) => return failure(reason)
        Ok(m) => m
      }
      manifest = Some(m)
      let names = Array::makei(m.expected_count, i => m.filename(i).unwrap())
      let result : Json = {
        "checksums": @json.to_json(m.sha256 is Some(_)),
        "directory": @json.to_json(m.directory),
        "names": @json.to_json(names),
      }
      result.stringify()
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
