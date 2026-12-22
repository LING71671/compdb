///|
const VERSION : String = "0.2.0"

///|
let usage =
  #|MoonCompDB — work with Clang JSON compilation databases
  #|  mooncompdb check FILE [--files] [--includes] [--syntax STYLE] [--clangd] [--json]
  #|  mooncompdb stats FILE [--syntax STYLE] [--clangd]
  #|  mooncompdb merge FILE ... [--syntax STYLE] [--resolve-directories] [--clangd] [--report | -o FILE]
  #|  mooncompdb normalize FILE --syntax STYLE [--resolve-directories] [--clangd] [-o FILE]
  #|  mooncompdb plan FILE MAPPINGS [OPTIONS] [--details] [--fail-on-review]
  #|  mooncompdb remap FILE MAPPINGS [OPTIONS] [-o FILE]
  #|
  #|MAPPINGS   OLD_DIR NEW_DIR, repeated --map OLD_DIR NEW_DIR, or --map-file FILE
  #|OPTIONS    --syntax windows|posix, --rebase-relative, --clangd
  #|
  #|The most specific directory wins. Each path is mapped once.
  #|Use --rebase-relative when moving sources and build directories separately.
  #|Use the original build host's syntax to convert command strings to arguments.
  #|--resolve-directories anchors relative working directories to each input's parent.
  #|merge --report links each output record to its one-based input and entry numbers.
  #|--clangd resolves working directories and drops extension fields in the output.
  #|check --clangd reports compatibility issues without launching clangd.
  #|--includes checks explicit header search directories without running a compiler.
  #|--details shows changed paths and one-based argument positions.
  #|--fail-on-review prints the plan and exits 1 if any record needs review.
  #|Read one input from - for stdin. Output defaults to stdout.
  #|-o, --output FILE creates a new file and refuses to overwrite existing data.
  #|Use -- before filenames starting with a dash. Use --version for the CLI version.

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
async fn migrate(opts : Options) -> Unit {
  let path = opts.inputs[0]
  let mappings = read_mappings(opts)
  let rows = read_database(path)
  let quoting = opts.quoting
  let rebase_relative = opts.rebase_relative
  let clangd = opts.clangd
  let database_dir = if rebase_relative || clangd {
    Some(database_directory(path))
  } else {
    None
  }
  if opts.command == "plan" {
    let report = @compdb.plan_many(
      rows,
      mappings,
      quoting?,
      details=opts.details,
      rebase_relative~,
      database_dir?,
      clangd~,
    ) catch {
      e => raise input_error(path, e)
    }
    @stdio.stdout.text.write(ToJson::to_json(report).stringify(indent=2) + "\n")
    if opts.fail_on_review && !report.review.is_empty() {
      @env.exit(1)
    }
  } else {
    let moved = @compdb.remap_many(
      rows,
      mappings,
      quoting?,
      rebase_relative~,
      database_dir?,
      clangd~,
    ) catch {
      e => raise input_error(path, e)
    }
    write_database(moved, opts.output)
  }
}

///|
async fn run(args : ArrayView[String]) -> Unit {
  match args {
    [] | ["--help"] | ["-h"] | ["help"] => return println(usage)
    ["--version"] | ["-V"] => return println("mooncompdb \{VERSION}")
    _ => ()
  }
  let opts = parse_options(args)
  let path = opts.inputs[0]
  let quoting = opts.quoting
  let resolve_directories = opts.resolve_directories
  let clangd = opts.clangd
  match opts.command {
    "stats" => {
      let db = read_database(path, quoting?, clangd~)
      println(ToJson::to_json(@compdb.stats(db)).stringify(indent=2))
    }
    "check" => check_database(path, opts)
    "merge" => {
      let inputs = []
      for file in opts.inputs {
        inputs.push(
          read_database(file, quoting?, resolve_directories~, clangd~),
        )
      }
      if opts.report {
        let report = @compdb.merge_report(inputs)
        let json : Json = {
          "inputs": ToJson::to_json(opts.inputs),
          "summary": ToJson::to_json(report.summary),
          "entries": ToJson::to_json(report.entries),
        }
        @stdio.stdout.text.write(json.stringify(indent=2) + "\n")
      } else {
        write_database(@compdb.merge(inputs), opts.output)
      }
    }
    "normalize" =>
      write_database(
        read_database(path, quoting?, resolve_directories~, clangd~),
        opts.output,
      )
    "plan" | "remap" => migrate(opts)
    _ => raise UsageError("unknown command. See mooncompdb --help")
  }
}

///|
pub async fn run_cli() -> Unit {
  run(@env.args()[1:]) catch {
    UsageError(message) => {
      @stdio.stderr.text.write(message + "\n")
      @env.exit(2)
    }
    err => {
      @stdio.stderr.text.write(describe_error(err) + "\n")
      @env.exit(1)
    }
  }
}
