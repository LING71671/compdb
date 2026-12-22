///|
/// A changed path or compiler argument. Argument positions start at one,
/// including the compiler. Command strings are split before comparison.
#derive(ToJson)
pub struct Edit {
  field : String
  argument : Int32?
  before : String
  after : String
}

///|
#derive(ToJson)
pub struct Change {
  entry : Int32
  file : String
  fields : Array[String]
  edits : Array[Edit]?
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
  rules : Mappings,
  quoting : Quoting?,
  edits? : Array[Edit],
) -> Entry raise {
  let current = match quoting {
    Some(style) => normalize_entry(entry, style)
    None => entry
  }
  if current.command is Some(command) && rules.mentions(command) {
    raise Failure(
      "opaque command mentions the old path. Choose --syntax windows or --syntax posix, or supply arguments",
    )
  }
  fn note(field : String, before : String, after : String, argument : Int32?) {
    if edits is Some(items) && before != after {
      items.push({ field, argument, before, after, })
    }
  }

  fn map_path(field : String, path : String) -> Json raise {
    let mapped = rules.replace(path)
    note(field, path, mapped, None)
    Json::string(mapped)
  }

  let obj = current.raw.copy()
  obj["directory"] = map_path("directory", current.directory)
  obj["file"] = map_path("file", current.file)
  if current.output is Some(output) {
    obj["output"] = map_path("output", output)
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
      let value = remap_arg(arg, rules) catch {
        e => raise Failure("argument \{i+1}: \{error_message(e)}")
      }
      note("arguments", arg, value, Some(i + 1))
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
/// Set `details=true` to include only the path values that actually change.
pub fn plan(
  entries : Array[Entry],
  from : String,
  dest : String,
  quoting? : Quoting,
  details~ : Bool = false,
) -> Plan raise {
  plan_many(entries, [{ from, to: dest, }], quoting?, details~)
}

///|
/// Preview simultaneous mappings. The longest matching directory wins.
/// A blocked entry appears only in review, never as a partial edit.
pub fn plan_many(
  entries : Array[Entry],
  mappings : Array[Mapping],
  quoting? : Quoting,
  details~ : Bool = false,
) -> Plan raise {
  let rules = Mappings::new(mappings)
  let changes = []
  let review = []
  let mut unchanged = 0
  for i, entry in entries {
    let edits = if details { Some([]) } else { None }
    let mapped = relocate(entry, rules, quoting, edits?) catch {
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
      changes.push(Change::{ entry: i + 1, file: entry.file, fields, edits, })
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
  remap_many(entries, [{ from, to: dest, }], quoting?)
}

///|
/// Apply all mappings once to the original values. Rules may overlap or swap
/// roots. A bad mapping or an ambiguous record rejects the entire database.
pub fn remap_many(
  entries : Array[Entry],
  mappings : Array[Mapping],
  quoting? : Quoting,
) -> Array[Entry] raise {
  let rules = Mappings::new(mappings)
  let result = []
  for i, entry in entries {
    let moved = relocate(entry, rules, quoting) catch {
      e => raise Failure("entry \{i+1}: \{error_message(e)}")
    }
    result.push(moved)
  }
  result
}
