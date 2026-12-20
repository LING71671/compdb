///|
let usage =
  #|MoonCompDB — work with Clang JSON compilation databases
  #|  stats FILE                   Describe records, duplicates and build variants
  #|  check FILE [--files] [--json]   Validate all records and optionally check local paths
  #|  merge FILE [FILE ...]        Write a deduplicated database to stdout
  #|  plan  FILE OLD_DIR NEW_DIR [--syntax windows|posix] [--details]   Preview changes and blockers
  #|  remap FILE OLD_DIR NEW_DIR [--syntax windows|posix]    Relocate to stdout
  #|  normalize FILE --syntax windows|posix                  Convert commands into argv
  #|Choose the source host's quoting. With no --syntax, shell strings are opaque.
  #|Inspect plan's review array before remapping. A blocked remap writes no database.
  #|plan --details shows only changed paths and arguments, numbered from one.
  #|check --json writes a report even on failure. An invalid database exits with status 1.
  #|Compiler commands are treated as data and never executed.

///|
fn describe_error(err : Error) -> String {
  match err {
    Failure(message) => message
    _ => err.to_string()
  }
}

///|
fn input_error(path : String, err : Error) -> Failure {
  Failure("\{path}: \{describe_error(err)}")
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
    ["check", path]
    | ["check", path, "--files" | "--json"]
    | ["check", path, "--files", "--json"]
    | ["check", path, "--json", "--files"] =>
      check_database(
        path,
        args[2:].contains("--files"),
        args[2:].contains("--json"),
      )
    ["merge", _, ..] => {
      let inputs = []
      for path in args[1:] {
        inputs.push(read_database(path))
      }
      @stdio.stdout.text.write(@compdb.encode(@compdb.merge(inputs)))
    }
    ["plan" | "remap", path, old, dest, .. rest] => {
      let (quoting, details) = match rest {
        [] => (None, false)
        ["--syntax", value] => (Some(parse_style(value)), false)
        ["--details"] if args[0] == "plan" => (None, true)
        ["--syntax", value, "--details"] | ["--details", "--syntax", value] if args[0] ==
          "plan" => (Some(parse_style(value)), true)
        _ =>
          raise Failure(
            "expected --syntax windows|posix or --details (plan only)",
          )
      }
      let rows = read_database(path)
      if args[0] == "plan" {
        let report = @compdb.plan(rows, old, dest, quoting?, details~) catch {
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
pub async fn run_cli() -> Unit {
  run(@env.args()[1:]) catch {
    err => {
      @stdio.stderr.text.write(describe_error(err) + "\n")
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
