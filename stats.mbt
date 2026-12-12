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
  let unique = merge([db])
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
    records: db.length(),
    unique_commands: unique.length(),
    exact_repeats: db.length() - unique.length(),
    source_files: counts.length(),
    files_with_variants: variants,
    shell_commands: shells,
  }
}
