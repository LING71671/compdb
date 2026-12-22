///|
/// List non-standard members without exposing their values. Older Clang
/// readers can reject the entire database on the first unknown member.
pub fn extension_keys(entry : Entry) -> Array[String] {
  let keys = []
  for key in entry.raw.keys() {
    match key {
      "directory" | "file" | "output" | "arguments" | "command" => ()
      _ => keys.push(key)
    }
  }
  keys.sort_by(String::lexical_compare)
  keys
}

///|
/// Return a record suitable for strict Clang database readers. Resolve
/// relative working directories first. If both representations exist,
/// normalize_entry must verify them before one may be discarded.
pub fn clangd_entry(entry : Entry) -> Entry raise {
  guard absolute(unix(entry.directory)) else {
    raise Failure("clangd export requires an absolute working directory")
  }
  check_drive(entry.file)
  if entry.output is Some(path) {
    check_drive(path)
  }
  if entry.command is Some(_) && entry.arguments is Some(_) {
    raise Failure(
      "verify command and arguments with --syntax windows or --syntax posix before clangd export",
    )
  }
  let keys = extension_keys(entry)
  if keys.is_empty() {
    return entry
  }
  let obj = entry.raw.copy()
  for key in keys {
    obj.remove(key)
  }
  record(Json::object(obj))
}
