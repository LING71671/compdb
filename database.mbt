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
/// Add the database location to input errors without nesting "Failure:" labels.
fn error_message(err : Error) -> String {
  match err {
    Failure(message) => message
    _ => err.to_string()
  }
}

///|
fn field(obj : Map[String, Json], key : String) -> String raise {
  guard obj.get(key) is Some(String(value)) &&
    !value.trim().is_empty() &&
    !value.contains_char('\u0000') else {
    raise Failure("expected a non-empty string in \{key}")
  }
  value
}

///|
fn record(item : Json) -> Entry raise {
  guard item is Object(raw) else { raise Failure("expected a command object") }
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
      let args = values.mapi((i, arg) => {
        guard arg is String(s) && !s.contains_char('\u0000') else {
          raise Failure("argument \{i+1}: expected a string without NUL")
        }
        s
      })
      guard !args.is_empty() && !args[0].trim().is_empty() else {
        raise Failure("missing compiler name")
      }
      Some(args)
    }
    _ => raise Failure("arguments must be a JSON array")
  }
  guard arguments is Some(_) || command is Some(_) else {
    raise Failure("missing command or arguments")
  }
  { directory, file, output, arguments, command, raw, }
}

///|
/// Tolerate one leading UTF-8 BOM from Windows editors without stripping
/// embedded characters in names, macro values or extension fields.
fn parse_document(source : String) -> Json raise {
  let input = match source.strip_prefix("\uFEFF") {
    Some(rest) => rest.to_owned()
    None => source
  }
  @json.parse(input, reject_duplicate_keys=true, preserve_number_repr=true)
}

///|
fn database_items(source : String) -> Array[Json] raise {
  let value = parse_document(source)
  guard value is Array(items) else { raise Failure("expected a JSON array") }
  items
}

///|
/// Validate each row independently so diagnostics can use its original index.
/// Malformed JSON, duplicate keys and a non-array root fail the whole document.
pub fn parse_records(source : String) -> Array[Result[Entry, String]] raise {
  database_items(source).map(item => {
    let row = record(item) catch { e => return Err(error_message(e)) }
    Ok(row)
  })
}

///|
/// Read a complete database. Stop at the first invalid entry, numbered from one.
pub fn parse(source : String) -> Array[Entry] raise {
  database_items(source).mapi((i, item) => {
    record(item) catch {
      e => raise Failure("entry \{i+1}: \{error_message(e)}")
    }
  })
}

///|
/// Sort object members for comparisons only. Arrays, including argument
/// lists, are ordered. Leave numeric representations and original rows intact.
fn comparison_value(value : Json) -> Json {
  match value {
    Object(fields) => {
      let keys = fields.keys().to_array()
      keys.sort()
      let sorted = Map([])
      for key in keys {
        sorted[key] = comparison_value(fields[key])
      }
      Json::object(sorted)
    }
    Array(items) => Json::array(items.map(comparison_value))
    _ => value
  }
}

///|
/// Keep the first occurrence of each complete record, including extension
/// fields. Different arguments or outputs remain distinct for the same file.
pub fn merge(databases : Array[Array[Entry]]) -> Array[Entry] {
  merge_entries(databases)
}

///|
/// Use the same identity and order for output and provenance. Ordinary
/// merges do not allocate per-occurrence locations or file names.
fn merge_entries(
  databases : Array[Array[Entry]],
  trace? : Array[MergeRecord],
) -> Array[Entry] {
  let seen : Map[String, Int32] = Map([])
  let entries = []
  for input, db in databases {
    for index, entry in db {
      let key = comparison_value(Json::object(entry.raw)).stringify()
      let position = match seen.get(key) {
        Some(found) => found
        None => {
          let next = entries.length()
          seen[key] = next
          entries.push(entry)
          if trace is Some(records) {
            records.push({
              entry: next + 1,
              file: source_path(entry),
              origins: [],
            })
          }
          next
        }
      }
      if trace is Some(records) {
        records[position].origins.push({ input: input + 1, entry: index + 1, })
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
