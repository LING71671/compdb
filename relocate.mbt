///|
fn unix(path : String) -> String {
  path.replace_all(old="\\", new="/")
}

///|
fn drive_absolute(path : String) -> Bool {
  path.length() >= 3 &&
  path[1].to_char() == Some(':') &&
  path[2].to_char() == Some('/') &&
  path[0].to_char() is Some(letter) &&
  letter.is_ascii_alphabetic()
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
  for component in clean.split("/") {
    if component == "." || component == ".." {
      raise Failure("prefix cannot contain dot or parent components")
    }
  }
  clean
}

///|
fn replace_path(path : String, old : String, dest : String) -> String raise {
  let name = unix(path)
  if name == old {
    return dest
  }
  if name.has_prefix(old + "/") {
    let suffix = name[old.length():]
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
    return dest + suffix.to_owned()
  }
  path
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
  mapping : StringView,
  old : String,
  dest : String,
) -> String raise {
  guard mapping.split_once("=") is Some((source, recorded)) &&
    !recorded.contains_char('=') else {
    if embedded_path(unix(arg), old) {
      raise Failure("ambiguous prefix map, expected \{flag}SOURCE=REPLACEMENT")
    }
    return arg
  }
  let path = replace_path(source.to_owned(), old, dest)
  guard !path.contains_char('=') else {
    raise Failure("relocated prefix map source contains '='")
  }
  flag + path + "=" + recorded.to_owned()
}

///|
fn remap_arg(arg : String, old : String, dest : String) -> String raise {
  let name = unix(arg)
  // Check complete paths first. A POSIX directory can start with /D or /I.
  if drive_absolute(name) || name == old || name.has_prefix(old + "/") {
    return replace_path(arg, old, dest)
  }
  if arg.has_prefix("-f") {
    for
      flag in [
        "-fdebug-prefix-map=", "-ffile-prefix-map=", "-fmacro-prefix-map=",
      ] {
      if arg.strip_prefix(flag) is Some(mapping) {
        return remap_prefix_map(arg, flag, mapping, old, dest)
      }
    }
  }
  // A colon before any assignment distinguishes /UNKNOWN:path from
  // a literal macro such as /DROOT=C:\work.
  if arg.has_prefix("/") &&
    arg.split_once(":") is Some((flag, path)) &&
    !flag.contains_char('=') {
    if flag.compare_ignore_ascii_case("/LIBPATH") == 0 {
      return flag.to_owned() + ":" + replace_path(path.to_owned(), old, dest)
    }
  } else if arg.has_prefix("-D") ||
    arg.has_prefix("-U") ||
    arg.has_prefix("/D") ||
    arg.has_prefix("/U") {
    return arg
  }
  let mut operand = name
  for
    flag in [
      "-fmodule-map-file=", "-fmodules-cache-path=", "-resource-dir=", "-imsvc",
      "/external:I", "/Fd", "/FI", "/Fp", "--sysroot=", "--gcc-toolchain=", "-isystem",
      "-iquote", "-idirafter", "-iframework", "-isysroot", "-include-pch", "-include",
      "-imacros", "-I", "-L", "-F", "-o", "-MF", "/I", "/Fo", "@",
    ] {
    if arg.strip_prefix(flag) is Some(tail) {
      let path = tail.to_owned()
      operand = unix(path)
      if absolute(operand) {
        return flag + replace_path(path, old, dest)
      }
      // A longer option may share a prefix with a short flag such as -o.
      // Still check the tail of -option=/work without flagging -I../work.
      break
    }
  }
  // Plain relative operands like ../work/a.c can contain the string /work.
  // Slash-prefixed switches such as /CUSTOM:C:/work are not POSIX paths.
  if embedded_path(operand, old) {
    raise Failure("unrecognized embedded compiler path")
  }
  arg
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
  if absolute(unix(entry.directory)) {
    return entry
  }
  let obj = entry.raw.copy()
  obj["directory"] = Json::string(under_directory(base, entry.directory))
  record(Json::object(obj))
}

///|
/// Relative file names in a database refer to each record's working directory.
pub fn source_path(entry : Entry) -> String {
  let file = unix(entry.file)
  if absolute(file) {
    return file
  }
  unix(entry.directory).trim_end(chars="/").to_owned() + "/" + file
}
