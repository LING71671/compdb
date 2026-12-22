///|
test "merge provenance tracks repeated inputs and every variant without command payloads" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/d","file":"a.c","arguments":["cc","-DPRIVATE=42","a.c"],"meta":{"z":0,"a":1}},
      #| {"directory":"/d","file":"a.c","arguments":["cc","-DPRIVATE=42","a.c"],"meta":{"a":1,"z":0}},
      #| {"directory":"/d","file":"a.c","arguments":["cc","-O3","a.c"]},
      #| {"directory":"/d","file":"b.c","command":"cc b.c"}]
    ),
  )
  let inputs = [rows, [], [rows[2], rows[0]]]
  let output = @compdb.merge(inputs)
  let report = @compdb.merge_report(inputs)
  assert_eq(report.summary.records, 6)
  assert_eq(report.summary.exact_repeats, 3)
  assert_eq(report.summary.unique_commands, output.length())
  assert_eq(report.summary.source_files, 2)
  assert_eq(report.summary.files_with_variants, ["/d/a.c"])
  assert_eq(report.summary.shell_commands, 1)
  assert_eq(report.entries.map(r => r.entry), [1, 2, 3])
  assert_eq(report.entries[0].origins.map(o => (o.input, o.entry)), [
    (1, 1),
    (1, 2),
    (3, 2),
  ])
  assert_eq(report.entries[1].origins.map(o => (o.input, o.entry)), [
    (1, 3),
    (3, 1),
  ])
  for i, item in report.entries {
    assert_eq(item.file, @compdb.source_path(output[i]))
    let first = item.origins[0]
    assert_eq(
      @compdb.encode([output[i]]),
      @compdb.encode([inputs[first.input - 1][first.entry - 1]]),
    )
  }
  let json = ToJson::to_json(report).stringify()
  assert_true(
    !json.contains("PRIVATE") &&
    !json.contains("meta") &&
    !json.contains("cc b.c"),
  )
  assert_true(@compdb.merge_report([]).entries.is_empty())
  assert_eq(@compdb.merge_report([[], []]).summary.records, 0)
}

///|
test "the same relative file in different working directories is distinct" {
  let db = @compdb.parse(
    (
      #|[{"directory":"/home/a","file":"a.c","command":"cc a.c"},
      #| {"directory":"/home/a","file":"a.c","command":"cc a.c"},
      #| {"directory":"/home/a","file":"a.c","command":"cc -O2 a.c"},
      #| {"directory":"/home/b","file":"a.c","command":"cc a.c"}]
    ),
  )
  let stats = @compdb.stats(db)
  assert_eq(stats.unique_commands, 3)
  assert_eq(stats.exact_repeats, 1)
  assert_eq(stats.source_files, 2)
  assert_eq(stats.files_with_variants, ["/home/a/a.c"])
}
