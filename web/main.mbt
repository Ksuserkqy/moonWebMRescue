///|
/// Pass an array of Uint8Arrays to the same library used by the CLI. Keep
/// validated media in the worker; only the requested output crosses back.
extern "js" fn register(
  inspect : (FixedArray[Bytes], Int32, Bool) -> String,
  materialize : (Int32) -> Bytes,
) -> Unit =
  #| (inspect, materialize) => { globalThis.webmRescue = { inspect, materialize }; }

///|
fn main {
  let mut current : @rescue.Recovery? = None
  register(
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
