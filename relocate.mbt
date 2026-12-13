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
  guard !path.contains_char('\u0000') else { fail("prefix cannot contain NUL") }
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
            fail("path leaves the selected prefix through ..")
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
fn remap_arg(arg : String, old : String, dest : String) -> String raise {
  if arg.has_prefix("-D") ||
    arg.has_prefix("-U") ||
    arg.has_prefix("/D") ||
    arg.has_prefix("/U") {
    // Avoid rewriting literal macros. A path under a POSIX /Data or /Users
    // prefix is still a path when it matches the selected directory.
    if arg.has_prefix("/") &&
      (unix(arg) == old || unix(arg).has_prefix(old + "/")) {
      return replace_path(arg, old, dest)
    }
    return arg
  }
  for
    flag in [
      "-fmodule-map-file=", "-fmodules-cache-path=", "-resource-dir=", "-imsvc",
      "/external:I", "/Fd", "/FI", "/Fp", "--sysroot=", "--gcc-toolchain=", "-isystem",
      "-iquote", "-idirafter", "-iframework", "-isysroot", "-include-pch", "-include",
      "-imacros", "-I", "-L", "-F", "-o", "-MF", "/I", "/Fo", "@",
    ] {
    if arg.strip_prefix(flag) is Some(tail) && absolute(unix(tail.to_owned())) {
      return flag + replace_path(tail.to_owned(), old, dest)
    }
  }
  if absolute(unix(arg)) {
    return replace_path(arg, old, dest)
  }
  if unix(arg).contains(old + "/") || unix(arg).has_suffix(old) {
    fail("unrecognized embedded compiler path")
  }
  arg
}

///|
/// Relative file names in a database refer to each record's working directory.
pub fn source_path(entry : Entry) -> String {
  if absolute(unix(entry.file)) {
    return unix(entry.file)
  }
  unix(entry.directory).trim_end(chars="/").to_owned() + "/" + unix(entry.file)
}
