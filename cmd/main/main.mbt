///|
let usage =
  #|MoonCompDB — work with Clang JSON compilation databases
  #|  stats FILE                   Describe records, duplicates and build variants
  #|  check FILE [--files]         Validate JSON and optionally check local paths
  #|  merge FILE [FILE ...]        Write a deduplicated database to stdout
  #|  remap FILE OLD_DIR NEW_DIR   Relocate recognized absolute paths on stdout
  #|Compiler commands are treated as data and never executed.

///|
async fn run(args : ArrayView[String]) -> Unit {
  match args {
    [] | ["--help"] | ["-h"] | ["help"] => println(usage)
    ["stats", path] => {
      let db = @compdb.parse(@fs.read_text(path))
      println(ToJson::to_json(@compdb.stats(db)).stringify(indent=2))
    }
    ["check", path] => {
      let records = @compdb.parse(@fs.read_text(path))
      println("OK: \{records.length()} records")
    }
    ["check", path, "--files"] => {
      let records = @compdb.parse(@fs.read_text(path))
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
        let rows = @compdb.parse(@fs.read_text(path)) catch {
          e => fail("\{path}: \{e}")
        }
        inputs.push(rows)
      }
      @stdio.stdout.text.write(@compdb.encode(@compdb.merge(inputs)))
    }
    ["remap", path, old, dest] => {
      let rows = @compdb.parse(@fs.read_text(path))
      @stdio.stdout.text.write(@compdb.encode(@compdb.remap(rows, old, dest)))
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
