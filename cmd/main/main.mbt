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
  #|Compiler commands are treated as data and never executed.

///|
async fn read_database(path : String) -> Array[@compdb.Entry] {
  let source = @fs.read_text(path)
  @compdb.parse(source) catch {
    e => fail("\{path}: \{e}")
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
            "entry \{i+1}: not a directory or missing \{row.directory}\n",
          )
          missing += 1
        }
        if !@fs.exists(file) || @fs.kind(file, follow_symlink=true) != Regular {
          @stdio.stderr.text.write(
            "entry \{i+1}: not a regular file or missing \{file}\n",
          )
          missing += 1
        }
      }
      guard missing == 0 else { fail("\{missing} invalid paths") }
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
        _ => fail("expected --syntax windows or --syntax posix")
      }
      let rows = read_database(path)
      if args[0] == "plan" {
        println(
          ToJson::to_json(@compdb.plan(rows, old, dest, quoting?)).stringify(
            indent=2,
          ),
        )
      } else {
        @stdio.stdout.text.write(
          @compdb.encode(@compdb.remap(rows, old, dest, quoting?)),
        )
      }
    }
    ["normalize", path, "--syntax", value] => {
      let style = parse_style(value)
      let rows = read_database(path)
      let output = []
      for i, row in rows {
        let normalized = @compdb.normalize_entry(row, style) catch {
          e => fail("entry \{i+1}: \{e}")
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
      @stdio.stderr.text.write("\{err}\n")
      @env.exit(1)
    }
  }
}

///|
fn parse_style(value : String) -> @compdb.Quoting raise {
  match value {
    "windows" => @compdb.Windows
    "posix" => @compdb.Posix
    _ => fail("choose the source host syntax: windows or posix")
  }
}
