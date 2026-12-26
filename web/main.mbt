///|
/// Pass an array of Uint8Arrays to the same library used by the CLI. Keep
/// validated media in the worker; only the requested output crosses back.
extern "js" fn register(
  manifest : (String) -> String,
  inspect : (FixedArray[Bytes], Int32, Bool) -> String,
  materialize : (Int32) -> Bytes,
) -> Unit =
  #| (manifest, inspect, materialize) => { globalThis.webmRescue = { manifest, inspect, materialize }; }

///|
/// Resolve every intended slot in MoonBit, using the same validation and
/// numbering as the CLI. Browser File objects stay outside the core.
fn resolve_manifest(text : String) -> String {
  let result : Json = match @rescue.parse_manifest(text) {
    Err(reason) => { "error": @json.to_json(reason) }
    Ok(m) => {
      let names = Array::makei(m.expected_count, i => m.filename(i).unwrap())
      {
        "base": @json.to_json(m.sequence_base),
        "directory": @json.to_json(m.directory),
        "names": @json.to_json(names),
      }
    }
  }
  result.stringify()
}

///|
fn main {
  let mut current : @rescue.Recovery? = None
  register(
    resolve_manifest,
    fn(raw, base, keep_prefix) {
      let plan = @rescue.recover(
        Array::from_fixed_array(raw),
        base~,
        keep_prefix~,
      )
      current = Some(plan)
      @json.to_json(plan.report).stringify()
    },
    fn(i) {
      guard current is Some(plan) && plan.output(i) is Some(bytes) else {
        return b""
      }
      bytes
    },
  )
}
