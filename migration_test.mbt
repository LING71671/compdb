///|
test "detailed plans show only rewritten values from complete records" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/old/build","file":"/old/a.c","output":"/old/a.o","command":"cc -DVALUE=/old/private -I/old/inc -c /old/a.c"},
      #| {"directory":"/old","file":"bad.c","arguments":["cc","-I/old/partial","--custom=/old/flag"]},
      #| {"directory":"/third","file":"other.c","command":"cc other.c"}]
    ),
  )
  let quoting = @compdb.Posix
  let simple = @compdb.plan(rows, "/old", "/new", quoting~)
  assert_true(simple.changes[0].edits is None)
  let report = @compdb.plan(rows, "/old", "/new", quoting~, details=true)
  assert_eq(report.review.map(r => r.entry), [2])
  assert_eq(report.changes.map(c => c.entry), [1, 3])
  let edits = report.changes[0].edits.unwrap()
  assert_eq(edits.map(e => e.field), [
    "directory", "file", "output", "arguments", "arguments",
  ])
  assert_eq(edits.map(e => e.argument), [None, None, None, Some(3), Some(5)])
  assert_eq(edits.map(e => e.before), [
    "/old/build", "/old/a.c", "/old/a.o", "-I/old/inc", "/old/a.c",
  ])
  assert_eq(edits.map(e => e.after), [
    "/new/build", "/new/a.c", "/new/a.o", "-I/new/inc", "/new/a.c",
  ])
  assert_true(report.changes[1].edits.unwrap().is_empty())
  let json = ToJson::to_json(report).stringify()
  assert_true(!json.contains("private") && !json.contains("partial"))
}

///|
test "preflight returns every blocker and keeps unmodified rows distinct" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/old","file":"ok.cc","arguments":["c++","-I/old/include","ok.cc"]},
      #| {"directory":"/keep","file":"f.c","arguments":["cc","-I/older","f.c"]},
      #| {"directory":"/old","file":"x.c","command":"cc /old/x.c"},
      #| {"directory":"/old","file":"a.c","arguments":["cc","--custom=/old/src","a.c"]},
      #| {"directory":"/old","file":"/old/../escape.c","arguments":["cc","x.c"]}]
    ),
  )
  let report = @compdb.plan(rows, "/old", "/new")
  assert_eq(report.records, 5)
  assert_eq(report.unchanged, 1)
  assert_eq(report.changes[0].fields, ["directory", "arguments"])
  assert_eq(report.review.map(issue => issue.entry), [3, 4, 5])
  assert_true(
    (Some(@compdb.remap(rows, "/old", "/new")) catch { _ => None }) is None,
  )
  assert_eq(rows[0].directory, "/old")
  let explicit = @compdb.plan(rows, "/old", "/new", quoting=@compdb.Posix)
  assert_eq(explicit.review.length(), 2)
  assert_eq(explicit.changes.length(), 2)
}

///|
test "opt-in migration converts CMake command strings and keeps macros literal" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"C:/Work Dir/build","file":"C:/Work Dir/src/a.c","command":"gcc.exe -I\"C:/Work Dir/include\" -DROOT=\"C:/Work Dir/raw\" -c \"C:\\Work Dir\\src\\a.c\"","extra":7}]
    ),
  )
  let migrated = @compdb.remap(
    rows,
    "C:\\Work Dir",
    "E:/New",
    quoting=@compdb.Windows,
  )
  assert_eq(migrated[0].command, None)
  assert_eq(
    migrated[0].arguments,
    Some([
      "gcc.exe", "-IE:/New/include", "-DROOT=C:/Work Dir/raw", "-c", "E:/New/src/a.c",
    ]),
  )
  assert_true(@compdb.encode(migrated).contains("\"extra\": 7"))
}

///|
test "relative operands remain unchanged while recognized attached paths move" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/old","file":"x.c","arguments":["cc","-fmodule-map-file=/old/module.map","@/old/build/args","./x.c","-UOLD","-DNAME=/old/macro"]}]
    ),
  )
  let result = @compdb.remap(rows, "/old", "/new")
  assert_eq(
    result[0].arguments,
    Some([
      "cc", "-fmodule-map-file=/new/module.map", "@/new/build/args", "./x.c", "-UOLD",
      "-DNAME=/old/macro",
    ]),
  )
}

///|
test "split macro definitions stay literal while adjacent include paths move" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/build","file":"a.c","arguments":["cc","-D","ROOT=/old/data","-I","/old/inc","a.c"]},
      #| {"directory":"C:/build","file":"b.c","command":"cl /D \"ROOT=C:/src/data dir\" /IC:/src/inc b.c"}]
    ),
  )
  let report = @compdb.plan(rows, "/old", "/new")
  assert_eq(report.review.length(), 0)
  assert_eq(report.changes[0].fields, ["arguments"])
  let posix = @compdb.remap(rows, "/old", "/new")
  assert_eq(
    posix[0].arguments,
    Some(["cc", "-D", "ROOT=/old/data", "-I", "/new/inc", "a.c"]),
  )
  let windows = @compdb.remap(rows, "C:/src", "D:/new", quoting=@compdb.Windows)
  assert_eq(
    windows[1].arguments,
    Some(["cl", "/D", "ROOT=C:/src/data dir", "/ID:/new/inc", "b.c"]),
  )
}

///|
test "rewriting arguments cannot silently disagree with a second opaque command" {
  let entries = @compdb.parse(
    (
      #|[{"directory":"/work","file":"x.c","arguments":["cc","/work/x.c"],"command":"cc x.c"}]
    ),
  )
  let report = @compdb.plan(entries, "/work", "/dest")
  assert_true(report.changes.is_empty())
  assert_eq(report.review.length(), 1)
  assert_true(report.review[0].reason.contains("opaque command"))
  let checked = @compdb.plan(entries, "/work", "/dest", quoting=@compdb.Posix)
  assert_true(checked.review[0].reason.contains("disagree"))
}
