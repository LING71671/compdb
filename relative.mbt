///|
fn check_database_dir(dir : String?) -> Unit raise {
  if dir is Some(name) &&
    (name.contains_char('\u0000') || !absolute(unix(name))) {
    raise Failure("expected an absolute database directory without NUL")
  }
}

///|
/// Compute a lexical path using the source machine's roots, never the host's
/// current directory. The server and share of a UNC name are both fixed.
fn lexical_path(path : String) -> String raise {
  let name = unix(path)
  guard absolute(name) else {
    raise Failure("expected an absolute working directory")
  }
  let network = name.has_prefix("//")
  let (prefix, rest) = if drive_absolute(name) {
    (name[:3].to_owned(), name[3:])
  } else if network {
    ("//", name[2:])
  } else {
    ("/", name[1:])
  }
  let floor = if network { 2 } else { 0 }
  let parts : Array[String] = []
  for part in rest.split("/") {
    match part {
      "" | "." => ()
      ".." => {
        guard parts.length() > floor else {
          raise Failure("relative path crosses a filesystem root")
        }
        ignore(parts.pop())
      }
      _ => parts.push(part.to_owned())
    }
  }
  guard parts.length() >= floor else {
    raise Failure("expected a network path with a server and a share")
  }
  prefix + parts.join("/")
}

///|
/// Keep an operand relative whenever it still denotes the intended file.
/// Otherwise an absolute target also works across drive and share boundaries.
priv struct Relocation {
  rules : Mappings
  before : String
  after : String
  rebase : Bool
}

///|
fn Relocation::path(self : Relocation, path : String) -> String raise {
  let name = unix(path)
  if absolute(name) {
    return self.rules.replace(path)
  }
  if !self.rebase || name.is_empty() {
    return path
  }
  if name.length() >= 2 &&
    name[1].to_char() == Some(':') &&
    name[0].to_char() is Some(letter) &&
    letter.is_ascii_alphabetic() {
    raise Failure("drive-relative paths require an explicit absolute path")
  }
  let source = lexical_path(under_directory(self.before, name))
  let target = self.rules.replace(source)
  let implied = Some(lexical_path(under_directory(self.after, name))) catch {
    _ => None
  }
  if implied == Some(target) {
    return path
  }
  if name.has_suffix("/") && !target.has_suffix("/") {
    return target + "/"
  }
  target
}
