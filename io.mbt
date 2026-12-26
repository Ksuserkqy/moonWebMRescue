///|
/// 仅针对样例的 VP8 视频轨、毫秒时间码、已知长度 Cluster 与单帧 SimpleBlock。
extern "js" fn read_chunk(i : Int32) -> Bytes =
  #| (i) => {const fs=process.getBuiltinModule("fs");const p="fixtures/chunks/"+String(i).padStart(3,"0")+".bin";return fs.existsSync(p)?new Uint8Array(fs.readFileSync(p)):new Uint8Array()}

///|
extern "js" fn expected_count() -> Int32 =
  #| () => JSON.parse(process.getBuiltinModule("fs").readFileSync("fixtures/capture.json","utf8")).expected_count

///|
/// 可选导出原始流。只创建新文件。
extern "js" fn export_if_requested(i : Int32, data : Bytes) -> Unit =
  #| (i,b) => {if (process.argv.includes("--export")) process.getBuiltinModule("fs").writeFileSync("recovered-"+i+".webm", b, {flag:"wx"})}

///|
fn parts() -> (Array[Bytes], Array[Int32]) {
  let ranges = []
  let absent = []
  let mut buf = b""
  for i in 0..<expected_count() {
    let data = read_chunk(i)
    if data.length() == 0 {
      absent.push(i)
      if buf.length() > 0 {
        ranges.push(buf)
      }
      buf = b""
    } else {
      buf = buf + data
    }
  }
  if buf.length() > 0 {
    ranges.push(buf)
  }
  (ranges, absent)
}
