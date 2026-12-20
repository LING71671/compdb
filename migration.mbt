///|
#derive(ToJson)
pub struct Change {
  entry : Int32
  file : String
  fields : Array[String]
}

///|
#derive(ToJson)
pub struct Review {
  entry : Int32
  file : String
  reason : String
}

///|
#derive(ToJson)
pub struct Plan {
  records : Int32
  unchanged : Int32
  changes : Array[Change]
  review : Array[Review]
}

///|
fn changed_fields(before : Entry, after : Entry) -> Array[String] {
  let fields = []
  for key in ["directory", "file", "output", "arguments", "command"] {
    if before.raw.get(key) != after.raw.get(key) {
      fields.push(key)
    }
  }
  fields
}

///|
fn relocate(
  entry : Entry,
  old : String,
  target : String,
  quoting : Quoting?,
) -> Entry raise {
  let current = match quoting {
    Some(style) => normalize_entry(entry, style)
    None => entry
  }
  if current.command is Some(command) && unix(command).contains(old) {
    raise Failure(
      "opaque command mentions the old path. Choose --syntax windows or --syntax posix, or supply arguments",
    )
  }
  let obj = current.raw.copy()
  obj["directory"] = Json::string(replace_path(current.directory, old, target))
  obj["file"] = Json::string(replace_path(current.file, old, target))
  if current.output is Some(output) {
    obj["output"] = Json::string(replace_path(output, old, target))
  }
  if current.arguments is Some(args) {
    let rewritten = []
    let mut macro_value = false
    for i, arg in args {
      // The value of a separate -D or /D is literal, just like -DNAME=...
      if macro_value {
        rewritten.push(arg)
        macro_value = false
        continue
      }
      if i > 0 && (arg == "-D" || arg == "/D") {
        rewritten.push(arg)
        macro_value = true
        continue
      }
      let value = remap_arg(arg, old, target) catch {
        e => raise Failure("argument \{i+1}: \{error_message(e)}")
      }
      rewritten.push(value)
    }
    if current.command is Some(_) && args != rewritten {
      raise Failure(
        "entry also has an opaque command. Supply --syntax to verify it first",
      )
    }
    obj["arguments"] = ToJson::to_json(rewritten)
  }
  record(Json::object(obj))
}

///|
/// Visit every record without executing any command or opening response files.
/// Failed records are counted separately and never included in the change list.
pub fn plan(
  entries : Array[Entry],
  from : String,
  dest : String,
  quoting? : Quoting,
) -> Plan raise {
  let old = root_path(from)
  let target = root_path(dest)
  let changes = []
  let review = []
  let mut unchanged = 0
  for i, entry in entries {
    let mapped = relocate(entry, old, target, quoting) catch {
      e => {
        review.push(Review::{
          entry: i + 1,
          file: entry.file,
          reason: error_message(e),
        })
        continue
      }
    }
    let fields = changed_fields(entry, mapped)
    if fields.is_empty() {
      unchanged += 1
    } else {
      changes.push(Change::{ entry: i + 1, file: entry.file, fields, })
    }
  }
  { records: entries.length(), unchanged, changes, review, }
}

///|
/// Apply an explicit mapping atomically in memory. With no quoting option
/// command strings remain opaque, and a required shell rewrite is refused.
pub fn remap(
  entries : Array[Entry],
  from : String,
  dest : String,
  quoting? : Quoting,
) -> Array[Entry] raise {
  let old = root_path(from)
  let target = root_path(dest)
  let result = []
  for i, entry in entries {
    let moved = relocate(entry, old, target, quoting) catch {
      e => raise Failure("entry \{i+1}: \{error_message(e)}")
    }
    result.push(moved)
  }
  result
}
