///|
fn unix(path : String) -> String {
  path.replace_all(old="\\", new="/")
}

///|
fn absolute(path : String) -> Bool {
  let chars = path.to_array()
  path.has_prefix("/") ||
  (
    chars.length() >= 3 &&
    chars[0].is_ascii_alphabetic() &&
    chars[1] == ':' &&
    chars[2] == '/'
  )
}

///|
fn root_path(path : String) -> String raise {
  let clean = unix(path).trim_end(chars="/").to_owned()
  guard absolute(clean) else {
    fail("use an absolute directory below the filesystem root for each prefix")
  }
  for component in clean.split("/") {
    if component == "." || component == ".." {
      fail("prefix cannot contain dot or parent components")
    }
  }
  clean
}

///|
fn replace_path(path : String, old : String, dest : String) -> String {
  let name = unix(path)
  if name == old {
    return dest
  }
  if name.has_prefix(old + "/") {
    return dest + name[old.length():].to_owned()
  }
  path
}

///|
fn remap_arg(arg : String, old : String, dest : String) -> String raise {
  for
    flag in [
      "--sysroot=", "--gcc-toolchain=", "-isystem", "-iquote", "-idirafter", "-iframework",
      "-isysroot", "-include-pch", "-include", "-imacros", "-I", "-L", "-F", "-o",
      "-MF", "/I", "/Fo", "@",
    ] {
    if arg.strip_prefix(flag) is Some(tail) && absolute(unix(tail.to_owned())) {
      return flag + replace_path(tail.to_owned(), old, dest)
    }
  }
  if absolute(unix(arg)) {
    return replace_path(arg, old, dest)
  }
  if unix(arg).contains(old + "/") &&
    !arg.has_prefix("-D") &&
    !arg.has_prefix("/D") {
    fail("unrecognized embedded path in compiler argument \{arg}")
  }
  arg
}

///|
/// Apply an explicit path mapping. A shell command remains opaque and is never run.
pub fn remap(
  entries : Array[Entry],
  from : String,
  dest : String,
) -> Array[Entry] raise {
  let old = root_path(from)
  let target = root_path(dest)
  let result = []
  for i, entry in entries {
    if entry.command is Some(command) && unix(command).contains(old) {
      fail(
        "entry \{i+1}: shell command mentions the old path. Supply an arguments array or regenerate this record",
      )
    }
    let obj = entry.raw.copy()
    obj["directory"] = Json::string(replace_path(entry.directory, old, target))
    obj["file"] = Json::string(replace_path(entry.file, old, target))
    if entry.output is Some(output) {
      obj["output"] = Json::string(replace_path(output, old, target))
    }
    if entry.arguments is Some(args) {
      let arguments = args.map(arg => Json::string(remap_arg(arg, old, target)))
      obj["arguments"] = Json::array(arguments)
    }
    result.push(record(Json::object(obj)))
  }
  result
}

///|
/// Relative file names in a database refer to each record's working directory.
pub fn source_path(entry : Entry) -> String {
  if absolute(unix(entry.file)) {
    return unix(entry.file)
  }
  unix(entry.directory).trim_end(chars="/").to_owned() + "/" + unix(entry.file)
}
