///|
let usage =
  #|MoonCompDB — work with Clang JSON compilation databases
  #|  stats FILE                   Describe records, duplicates and build variants
  #|  check FILE [--files]         Validate JSON and optionally check local paths
  #|  merge FILE [FILE ...]        Write a deduplicated database to stdout
  #|  plan  FILE OLD_DIR NEW_DIR [--syntax windows|posix]    Preview changes and blockers
  #|  remap FILE OLD_DIR NEW_DIR [--syntax windows|posix]    Relocate to stdout
  #|  normalize FILE --syntax windows|posix                  Convert commands into argv
  #|Choose the source host's quoting. With no --syntax, shell strings are opaque.
  #|Inspect plan's review array before remapping. A blocked remap writes no database.
  #|Compiler commands are treated as data and never executed.

///|
fn input_error(path : String, err : Error) -> Failure {
  match err {
    Failure(message) => Failure("\{path}: \{message}")
    _ => Failure("\{path}: \{err}")
  }
}

///|
async fn read_database(path : String) -> Array[@compdb.Entry] {
  let source = @fs.read_text(path)
  @compdb.parse(source) catch {
    e => raise input_error(path, e)
  }
}

///|
async fn run(args : ArrayView[String]) -> Unit {
  match args {
    [] | ["--help"] | ["-h"] | ["help"] => println(usage)
    ["stats", path] => {
      let db = read_database(path)
      println(ToJson::to_json(@compdb.stats(db)).stringify(indent=2))
    }
    ["check", path] => {
      let records = read_database(path)
      println("OK: \{records.length()} records")
    }
    ["check", path, "--files"] => {
      let records = read_database(path)
      let mut missing = 0
      for i, row in records {
        let file = @compdb.source_path(row)
        if !@fs.exists(row.directory) ||
          @fs.kind(row.directory, follow_symlink=true) != Directory {
          @stdio.stderr.text.write(
            "\{path}: entry \{i+1}: not a directory or missing \{row.directory}\n",
          )
          missing += 1
        }
        if !@fs.exists(file) || @fs.kind(file, follow_symlink=true) != Regular {
          @stdio.stderr.text.write(
            "\{path}: entry \{i+1}: not a regular file or missing \{file}\n",
          )
          missing += 1
        }
      }
      guard missing == 0 else { raise Failure("\{missing} invalid paths") }
      println("OK: \{records.length()} records")
    }
    ["merge", _, ..] => {
      let inputs = []
      for path in args[1:] {
        inputs.push(read_database(path))
      }
      @stdio.stdout.text.write(@compdb.encode(@compdb.merge(inputs)))
    }
    ["plan" | "remap", path, old, dest, .. rest] => {
      let quoting = match rest {
        [] => None
        ["--syntax", value] => Some(parse_style(value))
        _ => raise Failure("expected --syntax windows or --syntax posix")
      }
      let rows = read_database(path)
      if args[0] == "plan" {
        let report = @compdb.plan(rows, old, dest, quoting?) catch {
          e => raise input_error(path, e)
        }
        println(ToJson::to_json(report).stringify(indent=2))
      } else {
        let moved = @compdb.remap(rows, old, dest, quoting?) catch {
          e => raise input_error(path, e)
        }
        @stdio.stdout.text.write(@compdb.encode(moved))
      }
    }
    ["normalize", path, "--syntax", value] => {
      let style = parse_style(value)
      let rows = read_database(path)
      let output = []
      for i, row in rows {
        let normalized = @compdb.normalize_entry(row, style) catch {
          e => raise input_error("\{path}: entry \{i+1}", e)
        }
        output.push(normalized)
      }
      @stdio.stdout.text.write(@compdb.encode(output))
    }
    _ => {
      @stdio.stderr.text.write(usage + "\n")
      @env.exit(2)
    }
  }
}

///|
async fn main {
  run(@env.args()[1:]) catch {
    err => {
      let message = match err {
        Failure(msg) => msg
        _ => err.to_string()
      }
      @stdio.stderr.text.write(message + "\n")
      @env.exit(1)
    }
  }
}

///|
fn parse_style(value : String) -> @compdb.Quoting raise {
  match value {
    "windows" => @compdb.Windows
    "posix" => @compdb.Posix
    _ => raise Failure("choose the source host syntax: windows or posix")
  }
}
