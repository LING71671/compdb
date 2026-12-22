///|
#derive(ToJson)
priv struct CheckIssue {
  entry : Int32?
  argument : Int32?
  flag : String?
  code : String
  path : String?
  reason : String
}

///|
#derive(ToJson)
priv struct CheckReport {
  database : String
  records : Int32?
  issues : Array[CheckIssue]
}

///|
/// Share only the filesystem lookups. Keep a diagnostic for every occurrence
/// so a repeated path does not hide a second broken build configuration.
priv struct Inspection {
  issues : Array[CheckIssue]
  cache : Map[String, Result[@fs.FileKind?, String]]
}

///|
fn Inspection::report(
  self : Inspection,
  index : Int32,
  code : String,
  reason : String,
  path? : String,
  search? : @compdb.IncludeDirectory,
) -> Unit {
  self.issues.push({
    entry: Some(index),
    argument: search.map(p => p.argument),
    flag: search.map(p => p.flag),
    code,
    path,
    reason,
  })
}

///|
async fn Inspection::kind(
  self : Inspection,
  path : String,
) -> Result[@fs.FileKind?, String] {
  if self.cache.get(path) is Some(result) {
    return result
  }
  let result : Result[@fs.FileKind?, String] = try
    @fs.kind(path, follow_symlink=true)
  catch {
    @os_error.OsError(NotFound, ..) | @os_error.OsError(NotDirectory, ..) =>
      Ok(None)
    e => Err(describe_error(e))
  } noraise {
    kind => Ok(Some(kind))
  }
  self.cache[path] = result
  result
}

///|
async fn Inspection::check_path(
  self : Inspection,
  index : Int32,
  path : String,
  expected : @fs.FileKind,
  search? : @compdb.IncludeDirectory,
) -> Unit {
  fn report(code, reason) {
    self.report(index, code, reason, path~, search?)
  }
  match self.kind(path) {
    Err(reason) => report("path_error", reason)
    Ok(None) =>
      if search is Some(_) {
        report("missing_include", "include directory not found")
      } else if expected == Directory {
        report("missing_directory", "working directory not found")
      } else {
        report("missing_file", "source file not found")
      }
    Ok(Some(kind)) =>
      if kind != expected {
        if search is Some(_) {
          report("include_not_directory", "expected an include directory")
        } else if expected == Directory {
          report("not_directory", "expected a working directory")
        } else {
          report("not_regular_file", "expected a regular source file")
        }
      }
  }
}

///|
async fn Inspection::check_entry(
  self : Inspection,
  index : Int32,
  entry : @compdb.Entry,
  base : String,
  opts : Options,
) -> Unit {
  // Normalize once for both consumers. A command error does not prevent
  // independent file checks or reporting non-standard field names.
  let normalized = match opts.quoting {
    Some(style) =>
      Some(@compdb.normalize_entry(entry, style)) catch {
        e => {
          self.report(index, "invalid_command", describe_error(e))
          None
        }
      }
    None => Some(entry)
  }
  let resolved = if opts.files || opts.includes {
    Some(@compdb.resolve_directory(normalized.unwrap_or(entry), base)) catch {
      e => {
        self.report(
          index,
          "invalid_directory",
          describe_error(e),
          path=entry.directory,
        )
        None
      }
    }
  } else {
    None
  }
  if opts.files && resolved is Some(anchored) {
    self.check_path(index, anchored.directory, Directory)
    try @compdb.checked_source_path(anchored) catch {
      e =>
        self.report(index, "invalid_file", describe_error(e), path=entry.file)
    } noraise {
      file => self.check_path(index, file, Regular)
    }
  }
  if opts.clangd {
    let keys = @compdb.extension_keys(entry)
    if !keys.is_empty() {
      self.report(
        index,
        "extra_fields",
        "non-standard fields: " + keys.join(", "),
      )
    }
  }
  guard normalized is Some(row) else { return }
  if opts.clangd {
    ignore(@compdb.clangd_entry(row)) catch {
      e => self.report(index, "clangd_incompatible", describe_error(e))
    }
  }
  if opts.includes && resolved is Some(anchored) {
    if row.command is Some(_) {
      return self.report(
        index, "syntax_required", "choose --syntax windows or --syntax posix to check includes",
      )
    }
    let paths = @compdb.include_directories(anchored) catch {
      e => return self.report(index, "invalid_include", describe_error(e))
    }
    for search in paths {
      self.check_path(index, search.path, Directory, search~)
    }
  }
}

///|
async fn inspect_database(database : String, opts : Options) -> CheckReport {
  fn failed(code, err) -> CheckReport {
    let issue = CheckIssue::{
      entry: None,
      argument: None,
      flag: None,
      code,
      path: None,
      reason: describe_error(err),
    }
    { database, records: None, issues: [issue], }
  }
  let source = read_source(database) catch {
    e => return failed("read_error", e)
  }
  let rows = @compdb.parse_records(source) catch {
    e => return failed("invalid_database", e)
  }
  let state = Inspection::{ issues: [], cache: Map([]), }
  let base = @path.Path(database).dirname().to_string()
  for i, row in rows {
    match row {
      Err(reason) => state.report(i + 1, "invalid_entry", reason)
      Ok(entry) => state.check_entry(i + 1, entry, base, opts)
    }
  }
  { database, records: Some(rows.length()), issues: state.issues, }
}

///|
async fn check_database(path : String, opts : Options) -> Unit {
  let report = inspect_database(path, opts)
  if opts.json {
    @stdio.stdout.text.write(ToJson::to_json(report).stringify(indent=2) + "\n")
  } else if report.issues.is_empty() && report.records is Some(count) {
    println("OK: \{count} records")
  } else {
    for issue in report.issues {
      let location = match (issue.entry, issue.argument, issue.flag) {
        (Some(n), Some(i), Some(flag)) =>
          "\{path}: entry \{n}: argument \{i} (\{flag})"
        (Some(n), _, _) => "\{path}: entry \{n}"
        _ => path
      }
      let detail = match issue.path {
        Some(file) => "\{issue.reason}: \{file}"
        None => issue.reason
      }
      @stdio.stderr.text.write(location + ": " + detail + "\n")
    }
  }
  if !report.issues.is_empty() {
    @env.exit(1)
  }
}
