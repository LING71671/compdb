///|
async fn read_source(path : String) -> String {
  if path == "-" {
    @stdio.stdin.text.read_all()
  } else {
    @fs.read_text(path)
  }
}

///|
/// Retain the link's own parent when a database is reached via a symlink.
fn database_directory(path : String) -> String raise {
  @path.Path(path).dirname().resolve().to_string()
}

///|
async fn read_database(
  path : String,
  quoting? : @compdb.Quoting,
  resolve_directories~ : Bool = false,
  clangd~ : Bool = false,
) -> Array[@compdb.Entry] {
  let source = read_source(path) catch { e => raise input_error(path, e) }
  let entries = @compdb.parse(source) catch { e => raise input_error(path, e) }
  if quoting is None && !resolve_directories && !clangd {
    return entries
  }
  let base = if resolve_directories || clangd {
    Some(database_directory(path))
  } else {
    None
  }
  entries.mapi((i, entry) => {
    try {
      let row = if base is Some(dir) {
        @compdb.resolve_directory(entry, dir)
      } else {
        entry
      }
      let normalized = match quoting {
        Some(style) => @compdb.normalize_entry(row, style)
        None => row
      }
      if clangd {
        @compdb.clangd_entry(normalized)
      } else {
        normalized
      }
    } catch {
      e => raise input_error("\{path}: entry \{i+1}", e)
    }
  })
}

///|
async fn read_mappings(opts : Options) -> Array[@compdb.Mapping] {
  guard opts.map_file is Some(path) else { return opts.mappings }
  @compdb.parse_mappings(read_source(path)) catch {
    e => raise input_error(path, e)
  }
}

///|
/// Use an exclusive file in the destination directory. Close it before the
/// no-replace rename so the destination is never opened for truncation.
async fn stage_output(path : String) -> (String, @fs.File) {
  let stamp = @env.now()
  for n in 0..<16 {
    let temp = "\{path}.mooncompdb-\{stamp}-\{n}.tmp"
    let file = @fs.create(temp, allow_existing=false, permission=0o600) catch {
      @os_error.OsError(AlreadyExists, ..) => continue
      e => raise e
    }
    return (temp, file)
  }
  raise Failure("could not create a temporary output file")
}

///|
async fn fill_output(file : @fs.File, content : String) -> Unit {
  defer file.close()
  file.text.write(content)
}

///|
async fn install_output(path : String, content : String) -> Unit {
  let (temp, file) = stage_output(path)
  try {
    fill_output(file, content)
    @fs.rename(temp, path, replace=false)
  } catch {
    err => {
      @fs.remove(temp, allow_missing=true) catch {
        _ => ()
      }
      match err {
        @os_error.OsError(AlreadyExists, ..) =>
          raise Failure("output already exists, choose a new file")
        _ => raise err
      }
    }
  }
}

///|
async fn write_database(rows : Array[@compdb.Entry], output : String?) -> Unit {
  let content = @compdb.encode(rows)
  match output {
    None | Some("-") => @stdio.stdout.text.write(content)
    Some(path) =>
      install_output(path, content) catch {
        e => raise input_error(path, e)
      }
  }
}
