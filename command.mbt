///|
/// The caller selects the source build host's conventions. Never infer them
/// from the current operating system.
pub(all) enum Quoting {
  Windows
  Posix
}

///|
/// Decode only literal argv tokens. Shell expansion, redirection and command
/// chaining are never evaluated. Ask for an explicit argument array instead.
pub fn split_command(
  command : String,
  quoting : Quoting,
) -> Array[String] raise {
  guard !command.contains_any(chars="\u0000\r\n") else {
    raise Failure("expected a single command without NUL")
  }
  let args = match quoting {
    Windows => windows_args(command.to_array())
    Posix => posix_args(command.to_array())
  }
  guard !args.is_empty() &&
    !args[0].trim().is_empty() &&
    !args[0].contains_char('=') else {
    raise Failure("expected a compiler executable as the first argument")
  }
  args
}

///|
fn windows_args(s : Array[Char]) -> Array[String] raise {
  let result = []
  let mut i = 0
  while i < s.length() {
    if s[i] == ' ' || s[i] == '\t' {
      i += 1
      continue
    }
    let word = StringBuilder()
    let mut quoted = false
    while i < s.length() {
      let ch = s[i]
      if !quoted && (ch == ' ' || ch == '\t') {
        break
      }
      if !quoted && "|&<>^".contains_char(ch) {
        raise Failure("unsupported command operator")
      }
      if ch == '\\' && !result.is_empty() {
        let start = i
        while i < s.length() && s[i] == '\\' {
          i += 1
        }
        let count = i - start
        if i == s.length() || s[i] != '"' {
          word.write_string("\\".repeat(count))
          continue
        }
        word.write_string("\\".repeat(count / 2))
        if count % 2 == 1 {
          word.write_char('"')
          i += 1
          continue
        }
        // An even-length run leaves a syntactic quote to process below.
      }
      if s[i] == '"' {
        if quoted && i + 1 < s.length() && s[i + 1] == '"' && !result.is_empty() {
          word.write_char('"')
          i += 1
        } else {
          quoted = !quoted
        }
      } else {
        word.write_char(s[i])
      }
      i += 1
    }
    guard !quoted else {
      raise Failure("unclosed double quote in Windows command")
    }
    result.push(word.to_string())
  }
  result
}

///|
fn posix_args(s : Array[Char]) -> Array[String] raise {
  let result = []
  let mut i = 0
  while i < s.length() {
    if s[i] == ' ' || s[i] == '\t' {
      i += 1
      continue
    }
    let word = StringBuilder()
    let mut quote : Char? = None
    let start = i
    while i < s.length() {
      let ch = s[i]
      if quote is None && (ch == ' ' || ch == '\t') {
        break
      }
      if quote == Some(ch) {
        quote = None
      } else if quote == Some('\'') {
        word.write_char(ch)
      } else if quote is None && (ch == '\'' || ch == '"') {
        quote = Some(ch)
      } else if ch == '\\' {
        i += 1
        guard i < s.length() else { raise Failure("dangling command escape") }
        if quote == Some('"') &&
          !"\\\"$".contains_char(s[i]) &&
          s[i].to_int() != 96 {
          word.write_char('\\')
        }
        word.write_char(s[i])
      } else if ch == '$' ||
        ch.to_int() == 96 ||
        (
          quote is None &&
          (
            "|&;<>()*?[]".contains_char(ch) ||
            (i == start && (ch == '#' || ch == '~'))
          )
        ) {
        raise Failure("unsupported shell expansion or operator")
      } else {
        word.write_char(ch)
      }
      i += 1
    }
    guard quote is None else {
      raise Failure("unclosed quote in POSIX command")
    }
    result.push(word.to_string())
  }
  result
}

///|
/// Replace command strings with arguments and preserve tool-specific members.
pub fn normalize_entry(entry : Entry, quoting : Quoting) -> Entry raise {
  guard entry.command is Some(command) else { return entry }
  let args = split_command(command, quoting)
  if entry.arguments is Some(existing) && existing != args {
    raise Failure("command and arguments disagree")
  }
  let obj = entry.raw.copy()
  obj.remove("command")
  obj["arguments"] = ToJson::to_json(args)
  record(Json::object(obj))
}
