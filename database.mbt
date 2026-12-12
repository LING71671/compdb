///|
/// A validated record. Keep additional tool-specific fields in the original object.
pub struct Entry {
  directory : String
  file : String
  output : String?
  arguments : Array[String]?
  command : String?
  priv raw : Map[String, Json]
}

///|
fn field(obj : Map[String, Json], key : String) -> String raise {
  guard obj.get(key) is Some(String(value)) &&
    !value.trim().is_empty() &&
    !value.contains_char('\u0000') else {
    fail("expected a non-empty string in \{key}")
  }
  value
}

///|
fn record(item : Json) -> Entry raise {
  guard item is Object(raw) else { fail("expected a command object") }
  let directory = field(raw, "directory")
  let file = field(raw, "file")
  let output = if raw.contains("output") {
    Some(field(raw, "output"))
  } else {
    None
  }
  let command = if raw.contains("command") {
    Some(field(raw, "command"))
  } else {
    None
  }
  let arguments = match raw.get("arguments") {
    None => None
    Some(Array(values)) => {
      let args = values.map(arg => {
        guard arg is String(s) && !s.contains_char('\u0000') else {
          fail("invalid compiler argument")
        }
        s
      })
      guard !args.is_empty() && !args[0].trim().is_empty() else {
        fail("missing compiler name")
      }
      Some(args)
    }
    _ => fail("arguments must be a JSON array")
  }
  guard arguments is Some(_) || command is Some(_) else {
    fail("missing command or arguments")
  }
  { directory, file, output, arguments, command, raw, }
}

///|
pub fn parse(source : String) -> Array[Entry] raise {
  let value = @json.parse(
    source,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  )
  guard value is Array(items) else { fail("expected a JSON array") }
  let entries = []
  for i, item in items {
    let row = record(item) catch { e => fail("entry \{i+1}: \{e}") }
    entries.push(row)
  }
  entries
}

///|
/// Compare key-sorted objects for stable deduplication independent of member order.
fn fingerprint(entry : Entry) -> String {
  let keys = entry.raw.keys().to_array()
  keys.sort()
  let sorted = Map([])
  for k in keys {
    sorted[k] = entry.raw[k]
  }
  Json::object(sorted).stringify()
}

///|
pub fn merge(databases : Array[Array[Entry]]) -> Array[Entry] {
  let seen = Map([])
  let entries = []
  for db in databases {
    for entry in db {
      let key = fingerprint(entry)
      if !seen.contains(key) {
        seen[key] = true
        entries.push(entry)
      }
    }
  }
  entries
}

///|
pub fn encode(entries : Array[Entry]) -> String {
  Json::array(entries.map(fn(entry) { Json::object(entry.raw) })).stringify(
    indent=2,
  ) +
  "\n"
}
