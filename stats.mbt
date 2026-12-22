///|
#derive(ToJson)
pub struct Report {
  records : Int32
  unique_commands : Int32
  exact_repeats : Int32
  source_files : Int32
  files_with_variants : Array[String]
  shell_commands : Int32
}

///|
pub fn stats(db : Array[Entry]) -> Report {
  summarize(merge([db]), db.length())
}

///|
fn summarize(unique : Array[Entry], total : Int32) -> Report {
  let mut shells = 0
  let counts = Map([])
  let variants = []
  for entry in unique {
    if entry.command is Some(_) {
      shells += 1
    }
    let file = source_path(entry)
    let n = counts.get(file).unwrap_or(0) + 1
    counts[file] = n
    if n == 2 {
      variants.push(file)
    }
  }
  {
    records: total,
    unique_commands: unique.length(),
    exact_repeats: total - unique.length(),
    source_files: counts.length(),
    files_with_variants: variants,
    shell_commands: shells,
  }
}

///|
/// Both positions are one-based. Repeating a database at another input
/// position still gives its records distinct origins.
#derive(ToJson)
pub struct Origin {
  input : Int32
  entry : Int32
}

///|
/// The output position and all inputs for one distinct record, in encounter order.
#derive(ToJson)
pub struct MergeRecord {
  entry : Int32
  file : String
  origins : Array[Origin]
}

///|
#derive(ToJson)
pub struct MergeReport {
  summary : Report
  entries : Array[MergeRecord]
}

///|
/// Explain exactly which records merge would retain, without including
/// command strings, argument values or tool-specific metadata in the report.
pub fn merge_report(databases : Array[Array[Entry]]) -> MergeReport {
  let entries = []
  let distinct = merge_entries(databases, trace=entries)
  let total = databases.fold(init=0, (sum, db) => sum + db.length())
  { summary: summarize(distinct, total), entries, }
}
