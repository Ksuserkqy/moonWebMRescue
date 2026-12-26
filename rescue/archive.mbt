///|
/// ZIP's per-file CRC-32 covers both views, as though they were concatenated.
let zip_table : FixedArray[UInt32] = FixedArray::makei(256, fn(i) {
  let mut value = i.reinterpret_as_uint()
  for _ in 0..<8 {
    value = (value >> 1) ^ (if (value & 1U) == 0U { 0U } else { 0xedb88320U })
  }
  value
})

///|
fn zip_crc(parts : Array[BytesView]) -> UInt32 {
  let mut crc = 0xffffffffU
  for part in parts {
    for byte in part {
      let index = ((crc ^ byte.to_uint()) & 255U).reinterpret_as_int()
      crc = (crc >> 8) ^ zip_table[index]
    }
  }
  crc ^ 0xffffffffU
}

///|
/// Shared fields in the local header and directory entry, APPNOTE 4.3.7
/// and 4.3.12. Store the bytes as-is. Filenames are fixed ASCII, time is
/// 1980-01-01 00:00:00, and neither record has extra fields.
fn zip_fields(
  buf : @buffer.Buffer,
  name : Bytes,
  size : Int32,
  crc : UInt32,
) -> Unit {
  buf.write_uint16_le(10)
  buf.write_uint16_le(0)
  buf.write_uint16_le(0)
  buf.write_uint16_le(0)
  buf.write_uint16_le(0x21)
  buf.write_uint_le(crc)
  buf.write_int_le(size)
  buf.write_int_le(size)
  buf.write_uint16_le(name.length().to_uint16())
  buf.write_uint16_le(0)
}

///|
/// Return the ordered, read-only parts of a ZIP containing one WebM per
/// output and webmrescue.json. The caller supplies the report verbatim
/// as nonempty UTF-8 JSON, up to 32 MiB. Do not include private paths.
/// Returns None for an invalid report length or no usable media.
pub fn Recovery::zip_parts(
  self : Recovery,
  report_json : Bytes,
) -> Array[BytesView]? {
  guard !self.media.is_empty() &&
    !report_json.is_empty() &&
    report_json.length() <= 33554432 else {
    return None
  }
  // Recovery bounds: 256 MiB media, 64 MiB repeated initialization,
  // 1024 segments. With report and directory this fits signed offsets
  // and classic ZIP. Do not derive count or ranges from public arrays.
  let entries = self.media.length() + 1
  let directory = @buffer.Buffer(capacity=entries * 68 + 22)
  let output = []
  let mut offset = 0
  fn add(name : Bytes, data : Array[BytesView]) -> Unit {
    let mut size = 0
    for part in data {
      size += part.length()
    }
    let crc = zip_crc(data)
    let entry = @buffer.Buffer(capacity=30 + name.length())
    entry.write_int_le(0x04034b50)
    zip_fields(entry, name, size, crc)
    entry.write_bytesview(name[:])
    output.push(entry.to_bytes()[:])
    for part in data {
      output.push(part)
    }
    directory.write_int_le(0x02014b50)
    directory.write_uint16_le(0x0314) // Unix, ZIP 2.0
    zip_fields(directory, name, size, crc)
    directory.write_uint16_le(0) // no comment
    directory.write_uint16_le(0) // first disk
    directory.write_uint16_le(0) // binary
    directory.write_uint_le(0x81800000U) // regular file, mode 0600
    directory.write_int_le(offset)
    directory.write_bytesview(name[:])
    offset += entry.length() + size
  }
  for i in 0..<self.media.length() {
    let parts = self.output_parts(i).unwrap()
    let name = "recovered-\{i + 1}.webm"
    add(@utf8.encode(name[:]), [parts.header, parts.media])
  }
  add(b"webmrescue.json", [report_json[:]])
  let size = directory.length()
  directory.write_int_le(0x06054b50)
  directory.write_uint16_le(0)
  directory.write_uint16_le(0)
  directory.write_uint16_le(entries.to_uint16())
  directory.write_uint16_le(entries.to_uint16())
  directory.write_int_le(size)
  directory.write_int_le(offset)
  directory.write_uint16_le(0)
  output.push(directory.to_bytes()[:])
  Some(output)
}
