///|
fn unix(path : String) -> String {
  if !path.contains_char('\\') {
    return path
  }
  path.replace_all(old="\\", new="/")
}

///|
fn drive_absolute(path : String) -> Bool {
  drive_prefix(path) && path.length() >= 3 && path[2].to_char() == Some('/')
}

///|
fn drive_prefix(path : String) -> Bool {
  path.length() >= 2 &&
  path[1].to_char() == Some(':') &&
  path[0].to_char() is Some(letter) &&
  letter.is_ascii_alphabetic()
}

///|
/// Windows keeps a separate current directory for each drive. A database
/// cannot tell us where D:folder points, even if we know its own parent.
fn check_drive(path : String) -> Unit raise {
  let name = unix(path)
  if drive_prefix(name) && !drive_absolute(name) {
    raise Failure("drive-relative paths require an explicit absolute path")
  }
}

///|
fn absolute(path : String) -> Bool {
  path.has_prefix("/") || drive_absolute(path)
}

///|
fn root_path(path : String) -> String raise {
  guard !path.contains_char('\u0000') else {
    raise Failure("prefix cannot contain NUL")
  }
  let clean = unix(path).trim_end(chars="/").to_owned()
  guard absolute(clean) else {
    raise Failure(
      "use an absolute directory below the filesystem root for each prefix",
    )
  }
  let tail = if clean.has_prefix("//") { clean[2:] } else { clean[:] }
  if tail.contains("//") || (tail.has_prefix("/") && clean.has_prefix("//")) {
    raise Failure("prefix cannot contain empty path components")
  }
  if clean.has_prefix("//") && !tail.contains_char('/') {
    raise Failure("a network prefix needs both a server and a share")
  }
  for component in clean.split("/") {
    if component == "." || component == ".." {
      raise Failure("prefix cannot contain dot or parent components")
    }
  }
  clean
}

///|
/// Keep unrecognized options conservative, including search path lists.
/// Punctuation in a later file name does not turn a plain path into a switch.
fn embedded_path(arg : String, old : String) -> Bool {
  let mut rest = arg[:]
  while rest.split_once(old) is Some((before, after)) {
    let begins = before.is_empty() ||
      before.has_suffix("=") ||
      before.has_suffix(":") ||
      before.has_suffix(",") ||
      before.has_suffix(";") ||
      (before.has_prefix("-") && !before.contains_char('/'))
    if begins &&
      (
        after.is_empty() ||
        after.has_prefix("/") ||
        after.has_prefix("=") ||
        after.has_prefix(",") ||
        after.has_prefix(":") ||
        after.has_prefix(";")
      ) {
      return true
    }
    rest = after
  }
  false
}

///|
/// A prefix map has one physical directory and a logical name recorded in
/// the build output. Never relocate the logical name, even if it looks local.
fn remap_prefix_map(
  arg : String,
  flag : String,
  mapping : String,
  movement : Relocation,
) -> String raise {
  guard mapping.split_once("=") is Some((source, recorded)) &&
    !recorded.contains_char('=') else {
    if movement.rebase || movement.rules.embedded(unix(arg)) {
      raise Failure("ambiguous prefix map, expected \{flag}SOURCE=REPLACEMENT")
    }
    return arg
  }
  let path = movement.path(source.to_owned())
  guard !path.contains_char('=') else {
    raise Failure("relocated prefix map source contains '='")
  }
  flag + path + "=" + recorded.to_owned()
}

///|
fn remap_arg(
  arg : String,
  operand : Operand,
  movement : Relocation,
) -> String raise {
  match operand {
    Input => if arg == "-" { arg } else { movement.path(arg) }
    PrefixMap(flag, mapping) => remap_prefix_map(arg, flag, mapping, movement)
    Path(flag, path, attached) => {
      if path == "-" || path.is_empty() {
        return arg
      }
      if include_flag(flag) &&
        (path.has_prefix("=") || path.has_prefix("$SYSROOT")) {
        if movement.rebase || movement.rules.embedded(unix(path)) {
          raise Failure(
            "sysroot-relative search path requires an explicit directory",
          )
        }
        return arg
      }
      // A longer option may share a short prefix such as -o. Do not
      // accidentally rewrite -option=/work as a relative output file.
      let name = unix(path)
      if !absolute(name) && movement.rules.embedded(name) {
        raise Failure("unrecognized embedded compiler path")
      }
      let value = movement.path(path)
      if attached {
        flag + value
      } else {
        value
      }
    }
    Bare => {
      let name = unix(arg)
      if drive_absolute(name) || movement.rules.matching(name) is Some(_) {
        return movement.rules.replace(arg)
      }
      if movement.rules.embedded(name) {
        raise Failure("unrecognized embedded compiler path")
      }
      if name.contains_char('/') && !name.has_prefix("-") {
        return movement.path(arg)
      }
      arg
    }
  }
}

///|
/// Anchor a path without looking up symlinks or simplifying parent components.
fn under_directory(directory : String, path : String) -> String {
  let name = unix(path)
  if absolute(name) {
    return name
  }
  let base = unix(directory)
  if name == "." {
    return base
  }
  if base == "." {
    return name
  }
  base.trim_end(chars="/").to_owned() + "/" + name
}

///|
/// Resolve a relative working directory against the directory containing
/// its database. No filesystem access is performed. An absolute working
/// directory, file names, flags and extension members are left intact.
pub fn resolve_directory(entry : Entry, base : String) -> Entry raise {
  guard !base.trim().is_empty() && !base.contains_char('\u0000') else {
    raise Failure("expected a non-empty database directory without NUL")
  }
  check_drive(entry.directory)
  if absolute(unix(entry.directory)) {
    return entry
  }
  check_drive(base)
  let obj = entry.raw.copy()
  obj["directory"] = Json::string(under_directory(base, entry.directory))
  record(Json::object(obj))
}

///|
/// Relative file names refer to the record's working directory. Leave a
/// drive-relative name as written when computing a display or grouping key.
pub fn source_path(entry : Entry) -> String {
  let file = unix(entry.file)
  if absolute(file) || drive_prefix(file) {
    return file
  }
  unix(entry.directory).trim_end(chars="/").to_owned() + "/" + file
}

///|
/// Return a path for a filesystem lookup. Reject drive-relative names, whose
/// meaning would depend on the host's current directory for that drive.
pub fn checked_source_path(entry : Entry) -> String raise {
  check_drive(entry.directory)
  check_drive(entry.file)
  source_path(entry)
}
