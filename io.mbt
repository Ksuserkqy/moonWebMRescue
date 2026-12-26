///|
/// Node boundary. The manifest may name a direct child directory and plain
/// files only. Missing numbered files are holes; other I/O errors are fatal.
extern "js" fn read_bytes(
  path : String,
  directory : String,
  filename : String,
  limit : Int32,
  accept : (Bytes) -> Unit,
) -> String =
  #| (path, directory, filename, limit, accept) => {
  #|   const fs = process.getBuiltinModule("fs");
  #|   const paths = process.getBuiltinModule("path");
  #|   let fd;
  #|   try {
  #|     let file = path;
  #|     if (filename) {
  #|       const dir = paths.join(paths.dirname(path), directory);
  #|       if (!fs.lstatSync(dir).isDirectory()) return "invalid_directory";
  #|       file = paths.join(dir, filename);
  #|     }
  #|     const stat = fs.lstatSync(file, {throwIfNoEntry: false});
  #|     if (!stat) return filename ? "" : "file_not_found";
  #|     if (!stat.isFile()) return "not_regular_file";
  #|     fd = fs.openSync(file, fs.constants.O_RDONLY | (fs.constants.O_NOFOLLOW || 0));
  #|     const current = fs.fstatSync(fd);
  #|     if (!current.isFile() || current.ino !== stat.ino || current.dev !== stat.dev)
  #|       return "input_changed";
  #|     if (current.size > limit) return "input_too_large";
  #|     const bytes = new Uint8Array(current.size);
  #|     for (let n = 0; n < bytes.length;) {
  #|       const read = fs.readSync(fd, bytes, n, bytes.length - n, null);
  #|       if (read === 0) return "input_changed";
  #|       n += read;
  #|     }
  #|     const after = fs.fstatSync(fd);
  #|     if (after.size !== current.size || after.mtimeMs !== current.mtimeMs)
  #|       return "input_changed";
  #|     accept(bytes);
  #|     return "";
  #|   } catch {
  #|     return "read_failed";
  #|   } finally {
  #|     if (fd !== undefined) fs.closeSync(fd);
  #|   }
  #| }

///|
fn read_file(
  path : String,
  limit : Int32,
  directory~ : String = "",
  filename~ : String = "",
) -> Result[Bytes, String] {
  let mut value = b""
  let error = read_bytes(path, directory, filename, limit, data => value = data)
  if error == "" {
    Ok(value)
  } else {
    Err(error)
  }
}

///|
priv struct Capture {
  base : Int32
  chunks : Array[Bytes]
}

///|
fn read_capture(input : Input) -> Result[Capture, String] {
  let limit = 268435456
  let path = match input {
    Single(file) =>
      return read_file(file, limit).map(data => { base: 0, chunks: [data], })
    Manifest(path) => path
  }
  let raw = match read_file(path, 65536) {
    Err(code) => return Err(code)
    Ok(bytes) => bytes
  }
  let text = @utf8.decode(raw[:]) catch { _ => return Err("invalid_utf8") }
  let m = match @rescue.parse_manifest(text) {
    Err(code) => return Err(code)
    Ok(m) => m
  }
  let mut remaining = limit
  let chunks = []
  for slot in 0..<m.expected_count {
    guard m.filename(slot) is Some(filename) else { return Err("invalid_path") }
    match read_file(path, remaining, directory=m.directory, filename~) {
      Err(code) => return Err(code)
      Ok(data) => {
        remaining -= data.length()
        chunks.push(data)
      }
    }
  }
  Ok({ base: m.sequence_base, chunks, })
}

///|
/// Check the whole batch, then still use exclusive creation for each file.
/// On an ordinary write failure roll back only the same files we created.
extern "js" fn write_outputs(
  dir : String,
  count : Int32,
  produce : (Int32) -> Bytes,
) -> String =
  #| (dir, count, produce) => {
  #|   const fs = process.getBuiltinModule("fs");
  #|   const path = process.getBuiltinModule("path");
  #|   const created = [];
  #|   try {
  #|     fs.mkdirSync(dir, {recursive: true, mode: 0o700});
  #|     const names = Array.from({length: count}, (_, i) =>
  #|       path.join(dir, "recovered-" + (i + 1) + ".webm"));
  #|     if (names.some(name => fs.lstatSync(name, {throwIfNoEntry: false})))
  #|       return "output_exists";
  #|     for (const [i, name] of names.entries()) {
  #|       const fd = fs.openSync(name, "wx", 0o600);
  #|       try {
  #|         created.push([name, fs.fstatSync(fd)]);
  #|         fs.writeFileSync(fd, produce(i));
  #|       } finally {
  #|         fs.closeSync(fd);
  #|       }
  #|     }
  #|     return "";
  #|   } catch (error) {
  #|     let incomplete = false;
  #|     for (const [file, original] of created) {
  #|       try {
  #|         const now = fs.lstatSync(file);
  #|         if (original.dev === now.dev && original.ino === now.ino)
  #|           fs.unlinkSync(file);
  #|         else incomplete = true;
  #|       } catch { incomplete = true; }
  #|     }
  #|     if (incomplete) return "cleanup_incomplete";
  #|     return error.code === "EEXIST" ? "output_exists" : "write_failed";
  #|   }
  #| }
