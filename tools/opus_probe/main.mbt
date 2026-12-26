///|
/// Test adapter only. One JSON array of base64 packets, one array of results.
extern "js" fn batch(inspect : (Bytes) -> String) -> Unit =
  #| inspect => {
  #|   const inputs = JSON.parse(process.getBuiltinModule("fs").readFileSync(0, "utf8"));
  #|   const rows = inputs.map(s => inspect(Buffer.from(s, "base64")));
  #|   process.stdout.write("[" + rows.join(",") + "]");
  #| }

///|
fn main {
  batch(bytes => {
    @opus.inspect_packet(bytes[:])
    .map(@json.to_json)
    .unwrap_or(@json.null)
    .stringify()
  })
}
