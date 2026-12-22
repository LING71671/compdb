///|
test "clangd projection is explicit and the preview names discarded keys without values" {
  let db = @compdb.parse(
    (
      #|[{"directory":"/src","file":"a.c","arguments":["cc","a.c"],"output":"a.o",
      #| "vendor":{"private":"do not print"},"custom_id":9007199254740993},
      #| {"directory":"/sdk","file":"b.c","command":"cc b.c","tool":"extension"}]
    ),
  )
  let rules : Array[@compdb.Mapping] = [{ from: "/src", to: "/moved", }]
  let ordinary = @compdb.remap_many(db, rules)
  assert_eq(@compdb.extension_keys(ordinary[0]), ["custom_id", "vendor"])
  let preview = @compdb.plan_many(db, rules, clangd=true, details=true)
  assert_eq(preview.changes[0].fields, ["directory", "custom_id", "vendor"])
  assert_eq(preview.changes[1].fields, ["tool"])
  assert_true(preview.changes[1].edits.unwrap().is_empty())
  assert_true(!ToJson::to_json(preview).stringify().contains("do not print"))
  let output = @compdb.remap_many(db, rules, clangd=true)
  assert_eq(output[0].output, Some("a.o"))
  assert_eq(output[1].command, Some("cc b.c"))
  for i, row in output {
    assert_true(@compdb.extension_keys(row).is_empty())
    assert_eq(
      @compdb.encode([row]),
      @compdb.encode([@compdb.clangd_entry(ordinary[i])]),
    )
  }
  assert_true(@compdb.encode(db).contains("9007199254740993"))
}

///|
test "strict export requires resolved directories and consistent command representations" {
  let rows = @compdb.parse(
    (
      #|[{"directory":".","file":"a.c","arguments":["cc","a.c"]},
      #| {"directory":"/src","file":"b.c","command":"cc b.c","arguments":["cc","b.c"]},
      #| {"directory":"/src","file":"c.c","command":"cc c.c","arguments":["cc","other.c"]}]
    ),
  )
  let maps : Array[@compdb.Mapping] = [{ from: "/src", to: "/dst", }]
  let blocked = @compdb.plan_many(rows, maps, clangd=true)
  assert_eq(blocked.review.map(r => r.entry), [1, 2, 3])
  let report = @compdb.plan_many(
    rows,
    maps,
    database_dir="/src",
    quoting=@compdb.Posix,
    clangd=true,
  )
  assert_eq(report.review.map(r => r.entry), [3])
  assert_eq(report.changes.map(c => c.entry), [1, 2])
  assert_true(
    (Some(@compdb.remap_many(rows, maps, clangd=true)) catch { _ => None })
    is None,
  )
}
