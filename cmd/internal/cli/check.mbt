///|
#derive(ToJson)
priv struct CheckIssue {
  entry : Int32?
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
/// One filesystem lookup per path. An inaccessible entry must not prevent
/// later entries from being checked, even if a file disappears during a run.
async fn check_path(
  issues : Array[CheckIssue],
  index : Int32,
  path : String,
  expected : @fs.FileKind,
) -> Unit {
  fn report(code, reason) {
    issues.push({ entry: Some(index), code, path: Some(path), reason, })
  }
  let kind = @fs.kind(path, follow_symlink=true) catch {
    @os_error.OsError(NotFound, ..) | @os_error.OsError(NotDirectory, ..) => {
      if expected == Directory {
        report("missing_directory", "working directory not found")
      } else {
        report("missing_file", "source file not found")
      }
      return
    }
    e => {
      report("path_error", describe_error(e))
      return
    }
  }
  if kind != expected {
    if expected == Directory {
      report("not_directory", "expected a working directory")
    } else {
      report("not_regular_file", "expected a regular source file")
    }
  }
}

///|
async fn inspect_database(database : String, files : Bool) -> CheckReport {
  fn failed(code, err) -> CheckReport {
    let issue = CheckIssue::{
      entry: None,
      code,
      path: None,
      reason: describe_error(err),
    }
    { database, records: None, issues: [issue], }
  }
  let source = @fs.read_text(database) catch {
    e => return failed("read_error", e)
  }
  let rows = @compdb.parse_records(source) catch {
    e => return failed("invalid_database", e)
  }
  let issues : Array[CheckIssue] = []
  let base = @path.Path(database).dirname().to_string()
  for i, row in rows {
    match row {
      Err(reason) =>
        issues.push({
          entry: Some(i + 1),
          code: "invalid_entry",
          path: None,
          reason,
        })
      Ok(entry) =>
        if files {
          let resolved = @compdb.resolve_directory(entry, base)
          check_path(issues, i + 1, resolved.directory, Directory)
          check_path(issues, i + 1, @compdb.source_path(resolved), Regular)
        }
    }
  }
  { database, records: Some(rows.length()), issues, }
}

///|
async fn check_database(path : String, files : Bool, json : Bool) -> Unit {
  let report = inspect_database(path, files)
  if json {
    println(ToJson::to_json(report).stringify(indent=2))
  } else if report.issues.is_empty() && report.records is Some(count) {
    println("OK: \{count} records")
  } else {
    for issue in report.issues {
      let location = match issue.entry {
        Some(n) => "\{path}: entry \{n}"
        None => path
      }
      let detail = match issue.path {
        Some(file) => "\{issue.reason}: \{file}"
        None => issue.reason
      }
      @stdio.stderr.text.write("\{location}: \{detail}\n")
    }
  }
  if !report.issues.is_empty() {
    @env.exit(1)
  }
}
