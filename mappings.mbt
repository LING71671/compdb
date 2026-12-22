///|
/// One physical directory relocation. Both ends must be absolute, below
/// the filesystem root, with no dot or parent components.
#derive(ToJson)
pub(all) struct Mapping {
  from : String
  to : String
}

///|
/// Validate and order rules once per database. Never sort the caller's array.
priv struct Mappings {
  rules : Array[Mapping]
}

///|
fn Mappings::new(input : Array[Mapping]) -> Mappings raise {
  guard !input.is_empty() else {
    raise Failure("expected at least one directory mapping")
  }
  let seen = Map([])
  let rules = []
  for i, item in input {
    let from = root_path(item.from) catch {
      e => raise Failure("mapping \{i+1} from: \{error_message(e)}")
    }
    let to = root_path(item.to) catch {
      e => raise Failure("mapping \{i+1} to: \{error_message(e)}")
    }
    if seen.get(from) is Some(first) {
      raise Failure(
        "mapping \{i+1} repeats the source directory of mapping \{first}: \{from}",
      )
    }
    seen[from] = i + 1
    rules.push(Mapping::{ from, to, })
  }
  rules.sort_by((a, b) => b.from.length().compare(a.from.length()))
  { rules, }
}

///|
/// Parse a nonempty JSON array of objects with exactly "from" and "to".
/// Validate prefixes and reject duplicate keys or duplicate source directories.
pub fn parse_mappings(source : String) -> Array[Mapping] raise {
  let value = @json.parse(source, reject_duplicate_keys=true)
  guard value is Array(items) else {
    raise Failure("expected a JSON array of directory mappings")
  }
  let mappings = items.mapi((i, item) => {
    guard item is Object(obj) &&
      obj.length() == 2 &&
      obj.get("from") is Some(String(from)) &&
      obj.get("to") is Some(String(to)) else {
      raise Failure("mapping \{i+1}: expected only the strings 'from' and 'to'")
    }
    Mapping::{ from, to, }
  })
  ignore(Mappings::new(mappings))
  mappings
}

///|
/// The longest matching source wins. The returned target is never fed
/// through another rule, even for swaps and nested build trees.
fn Mappings::matching(self : Mappings, name : String) -> Mapping? {
  for rule in self.rules {
    if name.strip_prefix(rule.from) is Some(rest) &&
      (rest.is_empty() || rest.has_prefix("/")) {
      return Some(rule)
    }
  }
  None
}

///|
fn Mappings::replace(self : Mappings, path : String) -> String raise {
  let name = unix(path)
  let selected = self.matching(name)
  if absolute(name) && (name.contains("/.") || name.contains("//")) {
    let normalized = lexical_path(name)
    if selected.map(m => m.from) != self.matching(normalized).map(m => m.from) {
      raise Failure(
        "dot components or extra separators change the matching directory mapping",
      )
    }
  }
  guard selected is Some(rule) else { return path }
  let suffix = name[rule.from.length():]
  let mut depth = 0
  for part in suffix.split("/") {
    match part {
      "" | "." => ()
      ".." => {
        guard depth > 0 else {
          raise Failure("path leaves the selected prefix through ..")
        }
        depth -= 1
      }
      _ => depth += 1
    }
  }
  rule.to + suffix.to_owned()
}

///|
fn Mappings::embedded(self : Mappings, value : String) -> Bool {
  self.rules.any(rule => embedded_path(value, rule.from))
}

///|
fn Mappings::mentions(self : Mappings, command : String) -> Bool {
  let name = unix(command)
  self.rules.any(rule => name.contains(rule.from))
}
