///|
/// Pass an array of Uint8Arrays to the same library used by the CLI. Keep
/// validated media in the worker; only the requested output crosses back.
extern "js" fn register(
  manifest : (String) -> String,
  inspect : (FixedArray[Bytes], Bool, FixedArray[String]) -> String,
  materialize : (Int32) -> Bytes,
) -> Unit =
  #| (manifest, inspect, materialize) => { globalThis.webmRescue = { manifest, inspect, materialize }; }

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
    fn(i) {
      guard current is Some(plan) && plan.output(i) is Some(bytes) else {
        return b""
      }
      bytes
    },
  )
}
