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
  #|       const parent = fs.lstatSync(dir, {throwIfNoEntry: false});
  #|       if (!parent) return "missing_directory";
  #|       if (!parent.isDirectory()) return "invalid_directory";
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
  manifest : @rescue.Manifest?
  chunks : Array[Bytes]
  backups : Array[Bytes]
}

///|
/// List only the selected root. Passing an anchor path, even without a
/// manifest, lets all reads use the same regular-file and directory checks.
extern "js" fn list_root(
  dir : String,
  accept : (String, FixedArray[String]) -> Unit,
) -> String =
  #| (dir, accept) => {
  #|   const fs = process.getBuiltinModule("fs");
  #|   const path = process.getBuiltinModule("path");
  #|   let handle;
  #|   try {
  #|     const root = path.resolve(dir);
  #|     if (!fs.lstatSync(root).isDirectory()) return "invalid_directory";
  #|     const names = [];
  #|     handle = fs.opendirSync(root);
  #|     for (let item; (item = handle.readSync());) {
  #|       if (names.length >= 65536) return "invalid_range";
  #|       names.push(item.name);
  #|     }
  #|     accept(path.join(root, "capture.json"), names);
  #|     return "";
  #|   } catch {
  #|     return "read_failed";
  #|   } finally {
  #|     handle?.closeSync();
  #|   }
  #| }

///|
fn read_manifest(path : String) -> Result[@rescue.Manifest, String] {
  let raw = match read_file(path, 65536) {
    Err(code) => return Err(code)
    Ok(bytes) => bytes
  }
  let text = @utf8.decode(raw[:]) catch { _ => return Err("invalid_utf8") }
  @rescue.parse_manifest(text)
}

///|
fn read_capture(
  input : Input,
  backups~ : Array[String] = [],
) -> Result[Capture, String] {
  let limit = 268435456
  let (path, m) = match input {
    Single(file) =>
      return read_file(file, limit).map(data => {
        manifest: None,
        chunks: [data],
        backups: [],
      })
    Manifest(path) =>
      match read_manifest(path) {
        Err(code) => return Err(code)
        Ok(m) => (path, m)
      }
    Numbered(dir, first, last) => {
      let mut anchor = ""
      let mut files = []
      let error = list_root(dir, fn(path, names) {
        anchor = path
        files = Array::from_fixed_array(names)
      })
      guard error == "" else { return Err(error) }
      let found = @rescue.inspect_filenames(files).bind(series => {
        series.manifest(first, last)
      })
      match found {
        Err(code) => return Err(code)
        Ok(m) => (anchor, m)
      }
    }
  }
  if !backups.is_empty() {
    guard m.sha256 is Some(_) else { return Err("sha256_required") }
    guard backups.length() <= 65536 - m.expected_count else {
      return Err("backup_limit")
    }
  }
  let mut remaining = limit
  let chunks = []
  for slot in 0..<m.expected_count {
    guard m.filename(slot) is Some(filename) else { return Err("invalid_path") }
    match read_file(path, remaining, directory=m.directory, filename~) {
      // A separately stored manifest may be the only surviving original.
      Err("missing_directory") =>
        if backups.is_empty() {
          return Err("read_failed")
        } else {
          chunks.push(b"")
        }
      Err(code) => return Err(code)
      Ok(data) => {
        remaining -= data.length()
        chunks.push(data)
      }
    }
  }
  // Always charge the full file size before allocation, including duplicate
  // inputs and candidates which later prove unrelated to this recording.
  let copies = []
  for file in backups {
    match read_file(file, remaining) {
      Err(code) => return Err(code)
      Ok(data) => {
        remaining -= data.length()
        copies.push(data)
      }
    }
  }
  Ok({ manifest: Some(m), chunks, backups: copies, })
}

///|
/// Check the whole batch, then still use exclusive creation for each file.
/// On an ordinary write failure roll back only the same files we created.
extern "js" fn write_outputs(
  dir : String,
  count : Int32,
  zip : Bool,
  produce : (Int32, (Bytes, Int32, Int32) -> Unit) -> Unit,
) -> String =
  #| (dir, count, zip, produce) => {
  #|   const fs = process.getBuiltinModule("fs");
  #|   const path = process.getBuiltinModule("path");
  #|   const created = [];
  #|   try {
  #|     fs.mkdirSync(dir, {recursive: true, mode: 0o700});
  #|     const names = zip ? [path.join(dir, "webmrescue.zip")] :
  #|       Array.from({length: count}, (_, i) =>
  #|       path.join(dir, "recovered-" + (i + 1) + ".webm"));
  #|     if (names.some(name => fs.lstatSync(name, {throwIfNoEntry: false})))
  #|       return "output_exists";
  #|     for (const [i, name] of names.entries()) {
  #|       const fd = fs.openSync(name, "wx", 0o600);
  #|       try {
  #|         created.push([name, fs.fstatSync(fd)]);
  #|         produce(i, (bytes, offset, size) => {
  #|           fs.writeFileSync(fd, bytes.subarray(offset, offset + size));
  #|         });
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

///|
/// Use Node's platform implementation. Digests never substitute for decoding.
extern "js" fn sha256(data : Bytes) -> String =
  #| data => {
  #|   const crypto = process.getBuiltinModule("crypto");
  #|   return crypto.createHash("sha256").update(data).digest("hex");
  #| }

///|
fn Capture::analyze(
  self : Capture,
  keep_prefix : Bool,
) -> Result[(@rescue.Recovery, @rescue.BackupPlan?), String] {
  guard self.manifest is Some(m) else {
    return Ok((@rescue.recover(self.chunks, keep_prefix~), None))
  }
  let observed = self.observed(m)
  if self.backups.is_empty() {
    return m.recover(self.chunks, observed~, keep_prefix~).map(r => (r, None))
  }
  guard observed is Some(actual) else { return Err("sha256_required") }
  m
  .recover_with_backups(
    self.chunks,
    actual,
    self.backups,
    self.backups.map(slot_digest),
    keep_prefix~,
  )
  .map(pair => (pair.0, Some(pair.1)))
}

///|
fn slot_digest(data : Bytes) -> String {
  if data.is_empty() {
    ""
  } else {
    sha256(data)
  }
}

///|
fn Capture::observed(self : Capture, m : @rescue.Manifest) -> Array[String]? {
  if m.sha256 is Some(_) {
    Some(self.chunks.map(slot_digest))
  } else {
    None
  }
}

///|
fn Capture::profile(self : Capture) -> Result[@rescue.LossProfile, String] {
  match self.manifest {
    Some(m) => m.loss_profile(self.chunks, observed=self.observed(m))
    None => @rescue.loss_profile(self.chunks)
  }
}

///|
/// Construct a new manifest on stdout only. A stale reference must never be
/// silently replaced by a checksum of the very input being checked.
fn Capture::checksummed(self : Capture) -> Result[String, String] {
  guard self.manifest is Some(m) else { return Err("manifest_required") }
  guard m.sha256 is None else { return Err("already_checksummed") }
  guard self.chunks.iter().all(b => !b.is_empty()) else {
    return Err("incomplete_capture")
  }
  let tagged = match m.with_sha256(self.chunks.map(sha256)) {
    Err(code) => return Err(code)
    Ok(value) => value
  }
  let text = @json.to_json(tagged).stringify()
  guard @utf8.encode(text[:]).length() + 1 <= 65536 else {
    return Err("manifest_too_large")
  }
  Ok(text)
}
