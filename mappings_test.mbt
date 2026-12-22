///|
test "one row can move source, build and SDK independently without cascading" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/work/build/debug","file":"/work/src/app.c","output":"/work/build/app.o",
      #|  "arguments":["/sdk/bin/cc","-I/work/include","-isystem","/sdk/headers","-I/work/build/gen",
      #|    "-fdebug-prefix-map=/work/build=/work/src","-DROOT=/work/original","-c","/work/src/app.c",
      #|    "-o","/work/build/app.o","@/work/build/args","-I/work-old/inc"],"custom":{"id":41}},
      #| {"directory":"/vendor","file":"keep.c","arguments":["cc","keep.c"]}]
    ),
  )
  let rules : Array[@compdb.Mapping] = [
    { from: "/work", to: "/sdk", },
    { from: "/work/build/", to: "/new build", },
    { from: "/sdk", to: "/work", },
  ]
  let reversed = [rules[2], rules[1], rules[0]]
  let report = @compdb.plan_many(rows, rules, details=true)
  assert_eq(report.unchanged, 1)
  assert_true(report.review.is_empty())
  assert_eq(report.changes[0].fields, [
    "directory", "file", "output", "arguments",
  ])
  let migrated = @compdb.remap_many(rows, rules)
  assert_eq(migrated[0].directory, "/new build/debug")
  assert_eq(migrated[0].file, "/sdk/src/app.c")
  assert_eq(migrated[0].output, Some("/new build/app.o"))
  assert_eq(
    migrated[0].arguments,
    Some([
      "/work/bin/cc", "-I/sdk/include", "-isystem", "/work/headers", "-I/new build/gen",
      "-fdebug-prefix-map=/new build=/work/src", "-DROOT=/work/original", "-c", "/sdk/src/app.c",
      "-o", "/new build/app.o", "@/new build/args", "-I/work-old/inc",
    ]),
  )
  assert_eq(
    @compdb.encode(migrated),
    @compdb.encode(@compdb.remap_many(rows, reversed)),
  )
  assert_eq(@compdb.encode([migrated[1]]), @compdb.encode([rows[1]]))
  assert_true(@compdb.encode(migrated).contains("\"id\": 41"))
  assert_eq(rules[0].from, "/work")
  assert_eq(rows[0].directory, "/work/build/debug")
  let argv = migrated[0].arguments.unwrap()
  for edit in report.changes[0].edits.unwrap() {
    if edit.argument is Some(n) {
      assert_eq(argv[n - 1], edit.after)
      assert_eq(rows[0].arguments.unwrap()[n - 1], edit.before)
    }
  }
}

///|
test "JSON maps preserve spaces and equals signs and handle Windows and UNC roots" {
  let rules = @compdb.parse_mappings(
    (
      #|[{"from":"C:\\Work Area","to":"D:/dev=2"},{"from":"//server/share","to":"/shared"}]
    ),
  )
  let rows = @compdb.parse(
    (
      #|[{"directory":"C:/Work Area/debug","file":"C:\\Work Area\\app.c",
      #|  "command":"cl /I\"C:\\Work Area\\inc\" \"C:\\Work Area\\app.c\" /link /LIBPATH:\\\\server\\share\\lib"}]
    ),
  )
  assert_eq(@compdb.plan_many(rows, rules).review.length(), 1)
  let out = @compdb.remap_many(rows, rules, quoting=@compdb.Windows)
  assert_eq(out[0].directory, "D:/dev=2/debug")
  assert_eq(
    out[0].arguments,
    Some([
      "cl", "/ID:/dev=2/inc", "D:/dev=2/app.c", "/link", "/LIBPATH:/shared/lib",
    ]),
  )
  assert_eq(rules[0].from, "C:\\Work Area")
}

///|
test "invalid, empty or duplicate mappings fail even on an empty database" {
  for
    bad in [
      "[]",
      "{}",
      "[true]",
      "[{}]",
      (
        #|[{"from":"/a","to":"/b","extra":true}]
      ),
      (
        #|[{"from":"/a","to":1}]
      ),
      (
        #|[{"from":"/a","from":"/other","to":"/b"}]
      ),
      (
        #|[{"from":"/a","to":"/b"},{"from":"/a/","to":"/c"}]
      ),
      (
        #|[{"from":"C:/src","to":"/x"},{"from":"C:\\src\\","to":"/x"}]
      ),
      (
        #|[{"from":"relative","to":"/other"}]
      ),
    ] {
    assert_true((Some(@compdb.parse_mappings(bad)) catch { _ => None }) is None)
  }
  let original : @compdb.Mapping = { from: "/a", to: "/b", }
  for
    rules in [
      [],
      [original, original],
      [original, { from: "/lib", to: "../unsafe", }],
      [{ from: "//server", to: "/out", }],
      [{ from: "///src", to: "/out", }],
      [{ from: "/bad//name", to: "/out", }],
    ] {
    assert_true(
      (Some(@compdb.plan_many([], rules)) catch { _ => None }) is None,
    )
    assert_true(
      (Some(@compdb.remap_many([], rules)) catch { _ => None }) is None,
    )
  }
}

///|
test "any ambiguous mapping prevents output but preflight retains all row numbers" {
  let rules : Array[@compdb.Mapping] = [
    { from: "/src", to: "/new", },
    { from: "/src/gen", to: "/generated", },
    { from: "/build", to: "/out", },
  ]
  let rows = @compdb.parse(
    (
      #|[{"directory":"/build","file":"/src/app.c","arguments":["cc","/src/app.c"]},
      #| {"directory":"/build","file":"/src/gen/../app.c","arguments":["cc","a.c"]},
      #| {"directory":"/vendor","file":"a.c","arguments":["cc","--unknown=/build/tmp"]},
      #| {"directory":"/vendor","file":"a.c","command":"cc -I/src/gen a.c"}]
    ),
  )
  let report = @compdb.plan_many(rows, rules)
  assert_eq(report.changes.map(c => c.entry), [1])
  assert_eq(report.review.map(c => c.entry), [2, 3, 4])
  assert_true(
    (Some(@compdb.remap_many(rows, rules)) catch { _ => None }) is None,
  )
}

///|
test "parent components must stay within the selected prefix even if the path returns" {
  let entries = @compdb.parse(
    (
      #|[{"directory":"/work/src/../build","file":"x.c","arguments":["cc","x.c"]},
      #| {"directory":"/work/../work/build","file":"x.c","arguments":["cc","x.c"]},
      #| {"directory":"//server","file":"x.c","arguments":["cc","x.c"]}]
    ),
  )
  let result = @compdb.plan(entries, "/work", "/dest", details=true)
  assert_eq(result.changes.length(), 1)
  assert_eq(result.changes[0].edits.unwrap()[0].after, "/dest/src/../build")
  assert_eq(result.review.map(r => r.entry), [2, 3])
  assert_true(result.review[0].reason.contains("leaves"))
  assert_true(result.review[1].reason.contains("share"))
}
