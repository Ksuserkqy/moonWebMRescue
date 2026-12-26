///|
extern "js" fn read_chunk(i : Int32) -> Bytes =
  #| (i) => {
  #|   const fs = process.getBuiltinModule("fs");
  #|   const path = "fixtures/chunks/" + String(i).padStart(3, "0") + ".bin";
  #|   return fs.existsSync(path) ? fs.readFileSync(path) : new Uint8Array();
  #| }

///|
extern "js" fn expected_count() -> Int32 =
  #| () => JSON.parse(process.getBuiltinModule("fs").readFileSync("fixtures/capture.json","utf8")).expected_count

///|
extern "js" fn exporting() -> Bool =
  #| () => process.argv.includes("--export")

///|
extern "js" fn write_output(i : Int32, data : Bytes) -> Unit =
  #| (i, b) => process.getBuiltinModule("fs").writeFileSync("recovered-" + i + ".webm", b, {flag: "wx"})

///|
fn parts() -> Array[Bytes] {
  Array::makei(expected_count(), read_chunk)
}
