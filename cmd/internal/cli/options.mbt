///|
priv suberror UsageError {
  UsageError(String)
}

///|
priv struct Options {
  command : String
  inputs : Array[String]
  mappings : Array[@compdb.Mapping]
  map_file : String?
  quoting : @compdb.Quoting?
  output : String?
  details : Bool
  fail_on_review : Bool
  rebase_relative : Bool
  resolve_directories : Bool
  files : Bool
  includes : Bool
  json : Bool
  clangd : Bool
  report : Bool
}

///|
fn supports(command : String, flag : String) -> Bool {
  match flag {
    "--files" | "--includes" | "--json" => command == "check"
    "--details" | "--fail-on-review" => command == "plan"
    "--map" | "--map-file" | "--rebase-relative" =>
      command == "plan" || command == "remap"
    "--output" =>
      command == "merge" || command == "normalize" || command == "remap"
    "--resolve-directories" => command == "merge" || command == "normalize"
    "--report" => command == "merge"
    "--syntax" | "--clangd" => true
    _ => false
  }
}

///|
fn parse_options(args : ArrayView[String]) -> Options raise {
  guard args is [command, .. rest] &&
    command is ("check" | "merge" | "stats" | "normalize" | "plan" | "remap") else {
    raise UsageError("unknown command. See mooncompdb --help")
  }
  let inputs = []
  let mappings = []
  let flags : Map[String, String] = Map([])
  let mut positional = false
  let mut i = 0
  while i < rest.length() {
    let arg = rest[i]
    i += 1
    if positional || arg == "-" || !arg.has_prefix("-") {
      inputs.push(arg)
      continue
    }
    if arg == "--" {
      positional = true
      continue
    }
    let key = if arg == "-o" { "--output" } else { arg }
    guard supports(command, key) else {
      raise UsageError("\{command}: unsupported option \{arg}")
    }
    if key == "--map" {
      guard i + 1 < rest.length() &&
        !rest[i].has_prefix("-") &&
        !rest[i + 1].has_prefix("-") else {
        raise UsageError("expected --map OLD_DIR NEW_DIR")
      }
      mappings.push(@compdb.Mapping::{ from: rest[i], to: rest[i + 1], })
      i += 2
      continue
    }
    guard !flags.contains(key) else {
      raise UsageError("\{command}: duplicate option \{key}")
    }
    match key {
      "--map-file" | "--syntax" | "--output" => {
        guard i < rest.length() &&
          !rest[i].is_empty() &&
          (rest[i] == "-" || !rest[i].has_prefix("-")) else {
          raise UsageError("\{command}: missing value for \{key}")
        }
        flags[key] = rest[i]
        i += 1
      }
      _ => flags[key] = ""
    }
  }
  let quoting = match flags.get("--syntax") {
    Some("windows") => Some(@compdb.Windows)
    Some("posix") => Some(@compdb.Posix)
    Some(_) =>
      raise UsageError("choose the source host syntax: windows or posix")
    None if command == "normalize" =>
      raise UsageError("normalize requires --syntax windows or --syntax posix")
    None => None
  }
  let map_file = flags.get("--map-file")
  if flags.contains("--report") && flags.contains("--output") {
    raise UsageError(
      "merge --report prints a report and cannot create an output database",
    )
  }
  if command == "plan" || command == "remap" {
    if inputs.length() == 3 {
      mappings.insert(0, { from: inputs[1], to: inputs[2], })
      inputs.truncate(1)
    }
    guard inputs.length() == 1 && (!mappings.is_empty() || map_file is Some(_)) else {
      raise UsageError(
        "\{command}: expected FILE and OLD_DIR NEW_DIR, --map or --map-file",
      )
    }
    if map_file is Some(_) && !mappings.is_empty() {
      raise UsageError("use either --map-file or directory pairs")
    }
  } else if inputs.is_empty() || (command != "merge" && inputs.length() != 1) {
    raise UsageError("\{command}: expected a database path or - for stdin")
  }
  let mut stdin_used = map_file == Some("-")
  for path in inputs {
    if path == "-" {
      guard !stdin_used else {
        raise UsageError("standard input can only be read once")
      }
      stdin_used = true
    }
  }
  {
    command,
    inputs,
    mappings,
    map_file,
    quoting,
    output: flags.get("--output"),
    details: flags.contains("--details"),
    fail_on_review: flags.contains("--fail-on-review"),
    rebase_relative: flags.contains("--rebase-relative"),
    resolve_directories: flags.contains("--resolve-directories"),
    files: flags.contains("--files"),
    includes: flags.contains("--includes"),
    json: flags.contains("--json"),
    clangd: flags.contains("--clangd"),
    report: flags.contains("--report"),
  }
}
