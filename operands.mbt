///|
/// Keep the position of the value, including when the option is separate.
/// Unrelated arguments are neither treated as filesystem paths nor executed.
priv enum Operand {
  Bare
  Input
  Path(String, String, Bool) // flag, path, attached
  PrefixMap(String, String)
}

///|
fn include_flag(flag : String) -> Bool {
  match flag {
    "-I"
    | "-isystem"
    | "-iquote"
    | "-idirafter"
    | "-imsvc"
    | "/I"
    | "/external:I"
    | "-F"
    | "-iframework" => true
    _ => false
  }
}

///|
/// Test longer options first, for example -include-pch before -include.
/// An equals sign is part of the flag only for options which require it.
let path_flags : ReadOnlyArray[String] = [
  "-fmodule-map-file=", "-fmodules-cache-path=", "-resource-dir=", "-imsvc", "/external:I",
  "/Fd", "/FI", "/Fp", "--sysroot=", "--gcc-toolchain=", "-isystem", "-iquote", "-idirafter",
  "-iframework", "-isysroot", "-include-pch", "-include", "-imacros", "-I", "-L",
  "-F", "-o", "-MF", "/I", "/Fo", "@",
]

///|
/// After MSVC /link, switches such as /INCREMENTAL are no longer /I
/// search paths. Rewrite only known linker path options and response files.
fn linker_operand(arg : String) -> Operand {
  if arg.split_once(":") is Some((flag, value)) {
    for known in ["/LIBPATH", "/IMPLIB", "/OUT", "/PDB"] {
      if flag.compare_ignore_ascii_case(known) == 0 {
        return Path(flag.to_owned() + ":", value.to_owned(), true)
      }
    }
  }
  if arg.strip_prefix("@") is Some(path) {
    return Path("@", path.to_owned(), true)
  }
  Bare
}

///|
fn path_operand(arg : String) -> Operand? {
  if arg.has_prefix("-f") {
    for
      flag in [
        "-fdebug-prefix-map=", "-ffile-prefix-map=", "-fmacro-prefix-map=",
      ] {
      if arg.strip_prefix(flag) is Some(mapping) {
        return Some(PrefixMap(flag, mapping.to_owned()))
      }
    }
  }
  // A colon before any assignment distinguishes /UNKNOWN:path from /DNAME=C:\work.
  if arg.has_prefix("/") &&
    arg.split_once(":") is Some((flag, path)) &&
    !flag.contains_char('=') {
    if flag.compare_ignore_ascii_case("/LIBPATH") == 0 {
      return Some(Path(flag.to_owned() + ":", path.to_owned(), true))
    }
  } else if arg.has_prefix("-D") ||
    arg.has_prefix("-U") ||
    arg.has_prefix("/D") ||
    arg.has_prefix("/U") {
    return None
  }
  if arg == "-I-" {
    return None
  }
  if arg == "--sysroot" || arg == "-resource-dir" {
    return Some(Path(arg, "", false))
  }
  for flag in path_flags {
    if arg.strip_prefix(flag) is Some(tail) {
      let attached = !tail.is_empty() || flag.has_suffix("=") || flag == "@"
      return Some(Path(flag, tail.to_owned(), attached))
    }
  }
  Some(Bare)
}

///|
/// Share one scanner between migration and include-directory checks.
/// The first word is the compiler, and a separate macro value is always literal.
fn visit_operands(
  args : Array[String],
  source : String,
  rules : Mappings?,
  visit : (Int32, Operand) -> Unit raise,
) -> Unit raise {
  let mut i = 0
  let mut positional = false
  let mut linker = false
  while i < args.length() {
    let arg = args[i]
    let name = unix(arg)
    let operand = if positional || arg == source {
      Input
    } else if i == 0 ||
      drive_absolute(name) ||
      (rules is Some(map) && map.matching(name) is Some(_)) {
      Bare
    } else if linker {
      linker_operand(arg)
    } else if arg.compare_ignore_ascii_case("/link") == 0 {
      linker = true
      i += 1
      continue
    } else if arg == "--" {
      positional = true
      i += 1
      continue
    } else if arg == "-D" || arg == "/D" || arg == "-U" || arg == "/U" {
      i += 2
      continue
    } else {
      match path_operand(arg) {
        None => {
          i += 1
          continue
        }
        Some(Path(flag, _, false)) => {
          guard i + 1 < args.length() else {
            raise Failure("argument \{i+1}: expected a path after \{flag}")
          }
          i += 1
          Path(flag, args[i], false)
        }
        Some(other) => other
      }
    }
    visit(i, operand) catch {
      e => raise Failure("argument \{i+1}: \{error_message(e)}")
    }
    i += 1
  }
}

///|
/// An explicit include or framework search directory. The one-based position
/// points to the argument containing the path, not a separate option.
#derive(ToJson)
pub struct IncludeDirectory {
  argument : Int32
  flag : String
  path : String
}

///|
/// Resolve explicit search paths relative to the record's working directory.
/// Commands require an explicit quoting style. Never read a response file,
/// expand a sysroot placeholder, or consult the host compiler.
pub fn include_directories(
  entry : Entry,
  quoting? : Quoting,
) -> Array[IncludeDirectory] raise {
  let row = match quoting {
    Some(style) => normalize_entry(entry, style)
    None => entry
  }
  guard row.arguments is Some(args) && row.command is None else {
    raise Failure(
      "command requires --syntax windows or --syntax posix for include checks",
    )
  }
  check_drive(row.directory)
  let result = []
  visit_operands(args, row.file, None, (i, operand) => {
    if operand is Path(flag, path, _) && include_flag(flag) {
      guard !path.is_empty() else {
        raise Failure("empty search directory for \{flag}")
      }
      check_drive(path)
      if path.has_prefix("=") || path.has_prefix("$SYSROOT") {
        raise Failure(
          "sysroot-relative search path requires an explicit directory",
        )
      }
      result.push(IncludeDirectory::{
        argument: i + 1,
        flag,
        path: under_directory(row.directory, path),
      })
    }
  })
  result
}
