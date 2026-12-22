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
  rebase : Bool,
  database_dir : String?,
  clangd : Bool,
  edits? : Array[Edit],
) -> Entry raise {
  let current = match quoting {
    Some(style) => normalize_entry(entry, style)
    None => entry
  }
  let before = if database_dir is Some(dir) &&
    !absolute(unix(current.directory)) {
    check_drive(current.directory)
    lexical_path(under_directory(dir, current.directory))
  } else {
    current.directory
  }
  if rebase && !absolute(unix(before)) {
    raise Failure(
      "rebasing requires an absolute working directory. Resolve the database directory first",
    )
  }
  if rebase && current.command is Some(_) {
    raise Failure(
      "rebasing a command requires --syntax windows or --syntax posix",
    )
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

  let after = rules.replace(before)
  let movement = Relocation::{ rules, before, after, rebase, }
  fn map_path(field : String, path : String) -> Json raise {
    let mapped = movement.path(path)
    note(field, path, mapped, None)
    Json::string(mapped)
  }

  let obj = current.raw.copy()
  note("directory", current.directory, after, None)
  obj["directory"] = Json::string(after)
  obj["file"] = map_path("file", current.file)
  if current.output is Some(output) {
    obj["output"] = map_path("output", output)
  }
  if current.arguments is Some(args) {
    let rewritten = args.copy()
    visit_operands(args, current.file, Some(rules), (i, operand) => {
      let value = remap_arg(args[i], operand, movement)
      if args[i] != value {
        note("arguments", args[i], value, Some(i + 1))
        rewritten[i] = value
      }
    })
    if current.command is Some(_) && args != rewritten {
      raise Failure(
        "entry also has an opaque command. Supply --syntax to verify it first",
      )
    }
    obj["arguments"] = ToJson::to_json(rewritten)
  }
  let moved = record(Json::object(obj))
  if clangd {
    clangd_entry(moved)
  } else {
    moved
  }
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
/// With rebase_relative=true, compare relative operands from both workdirs.
/// Pass an absolute database_dir to anchor relative working directories.
/// With clangd=true, fields also lists the extension keys that will be dropped.
pub fn plan_many(
  entries : Array[Entry],
  mappings : Array[Mapping],
  quoting? : Quoting,
  details~ : Bool = false,
  rebase_relative~ : Bool = false,
  database_dir? : String,
  clangd~ : Bool = false,
) -> Plan raise {
  check_database_dir(database_dir)
  let rules = Mappings::new(mappings)
  let changes = []
  let review = []
  let mut unchanged = 0
  for i, entry in entries {
    let edits = if details { Some([]) } else { None }
    let mapped = relocate(
      entry,
      rules,
      quoting,
      rebase_relative,
      database_dir,
      clangd,
      edits?,
    ) catch {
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
    if clangd {
      fields.append(extension_keys(entry))
    }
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
/// Use the same rebase_relative, database_dir and clangd options as plan_many.
pub fn remap_many(
  entries : Array[Entry],
  mappings : Array[Mapping],
  quoting? : Quoting,
  rebase_relative~ : Bool = false,
  database_dir? : String,
  clangd~ : Bool = false,
) -> Array[Entry] raise {
  check_database_dir(database_dir)
  let rules = Mappings::new(mappings)
  let result = []
  for i, entry in entries {
    let moved = relocate(
      entry, rules, quoting, rebase_relative, database_dir, clangd,
    ) catch {
      e => raise Failure("entry \{i+1}: \{error_message(e)}")
    }
    result.push(moved)
  }
  result
}
