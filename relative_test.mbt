///|
test "database_dir participates in preview and output without mutating the input" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"../build","file":"../src/a.c","arguments":["cc","../src/a.c"]}]
    ),
  )
  let maps : Array[@compdb.Mapping] = [{ from: "/work/build", to: "/new/out", }]
  let database_dir = "/work/db"
  let plan = @compdb.plan_many(
    rows,
    maps,
    database_dir~,
    rebase_relative=true,
    details=true,
  )
  let out = @compdb.remap_many(rows, maps, database_dir~, rebase_relative=true)
  assert_eq(out[0].directory, "/new/out")
  assert_eq(out[0].file, "/work/src/a.c")
  assert_eq(plan.changes[0].edits.unwrap()[0].before, "../build")
  assert_eq(plan.changes[0].edits.unwrap()[0].after, out[0].directory)
  assert_eq(rows[0].directory, "../build")
  assert_true(
    (Some(@compdb.plan_many([], maps, database_dir=".")) catch { _ => None })
    is None,
  )
}

///|
test "rebase only relative paths that would resolve to a different target" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/repo/build","file":"../src/main.c","output":"obj/main.o",
      #| "arguments":["../tools/cc","-I../src/include","-I","generated","-isystem","../vendor",
      #|  "-D","ROOT=../src","-DHOME=/repo/build","-MF","obj/main.d","../src/main.c",
      #|  "-o","obj/main.o","@../src/build.rsp","-ffile-prefix-map=../src=/repo/build"]}]
    ),
  )
  let mappings : Array[@compdb.Mapping] = [
    { from: "/repo/src", to: "/code tree", },
    { from: "/repo/build", to: "/cache/linux", },
  ]
  let original = @compdb.remap_many(rows, mappings)
  assert_eq(original[0].file, "../src/main.c")
  assert_eq(original[0].arguments, rows[0].arguments)
  let moved = @compdb.remap_many(rows, mappings, rebase_relative=true)
  assert_eq(moved[0].directory, "/cache/linux")
  assert_eq(moved[0].file, "/code tree/main.c")
  assert_eq(moved[0].output, Some("obj/main.o"))
  assert_eq(
    moved[0].arguments,
    Some([
      "/repo/tools/cc", "-I/code tree/include", "-I", "generated", "-isystem", "/repo/vendor",
      "-D", "ROOT=../src", "-DHOME=/repo/build", "-MF", "obj/main.d", "/code tree/main.c",
      "-o", "obj/main.o", "@/code tree/build.rsp", "-ffile-prefix-map=/code tree=/repo/build",
    ]),
  )
  let preview = @compdb.plan_many(
    rows,
    mappings,
    rebase_relative=true,
    details=true,
  )
  assert_true(preview.review.is_empty())
  assert_eq(preview.changes[0].fields, ["directory", "file", "arguments"])
  assert_eq(preview.changes[0].edits.unwrap().map(e => e.argument), [
    None,
    None,
    Some(1),
    Some(2),
    Some(6),
    Some(12),
    Some(15),
    Some(16),
  ])
}

///|
test "source-only changes are visible from stationary build directories" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/workspace/build","file":"../src/main.c","output":"../src/out/main.o",
      #| "arguments":["cc","-iquote","../src/inc","-include","../src/config.h","-o","../src/out/main.o","../src/main.c"]}]
    ),
  )
  let moved = @compdb.remap_many(
    rows,
    [{ from: "/workspace/src", to: "/new", }],
    rebase_relative=true,
  )
  assert_eq(moved[0].directory, "/workspace/build")
  assert_eq(moved[0].file, "/new/main.c")
  assert_eq(moved[0].output, Some("/new/out/main.o"))
  assert_eq(
    moved[0].arguments,
    Some([
      "cc", "-iquote", "/new/inc", "-include", "/new/config.h", "-o", "/new/out/main.o",
      "/new/main.c",
    ]),
  )
}

///|
test "a whole tree move preserves relative spelling including Windows separators" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"C:\\Tree\\build","file":"..\\src\\main.cpp",
      #| "arguments":["cl","/I..\\src\\include","/Fo.\\obj\\","..\\src\\main.cpp"]}]
    ),
  )
  let rules : Array[@compdb.Mapping] = [{ from: "C:/Tree", to: "D:/New Tree", }]
  let whole = @compdb.remap_many(rows, rules, rebase_relative=true)
  assert_eq(whole[0].file, rows[0].file)
  assert_eq(whole[0].arguments, rows[0].arguments)
  rules.push({ from: "C:/Tree/src", to: "//server/share/sources", })
  let split = @compdb.remap_many(rows, rules, rebase_relative=true)
  assert_eq(split[0].file, "//server/share/sources/main.cpp")
  assert_eq(
    split[0].arguments,
    Some([
      "cl", "/I//server/share/sources/include", "/Fo.\\obj\\", "//server/share/sources/main.cpp",
    ]),
  )
}

///|
test "rebasing requires a working directory and explicitly parsed commands" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/repo/build","file":"../src/a.c","command":"cc -I../src/inc ../src/a.c"},
      #| {"directory":"build","file":"a.c","arguments":["cc","a.c"]},
      #| {"directory":"C:/repo","file":"C:src.c","arguments":["cl","C:src.c"]},
      #| {"directory":"//server/share/out","file":"../../escape.c","arguments":["cl","x.c"]},
      #| {"directory":"/repo","file":"x.c","arguments":["cc","-I"]}]
    ),
  )
  let rules : Array[@compdb.Mapping] = [{ from: "/repo/src", to: "/new src", }]
  let plan = @compdb.plan_many(rows, rules, rebase_relative=true)
  assert_eq(plan.review.map(r => r.entry), [1, 2, 3, 4, 5])
  assert_true(plan.review[0].reason.contains("--syntax"))
  assert_true(plan.review[1].reason.contains("absolute working directory"))
  assert_true(plan.review[2].reason.contains("drive-relative"))
  assert_true(plan.review[3].reason.contains("root"))
  assert_true(plan.review[4].reason.contains("argument 2"))
  let out = @compdb.remap_many(
    [rows[0]],
    rules,
    rebase_relative=true,
    quoting=@compdb.Posix,
  )
  assert_eq(out[0].arguments, Some(["cc", "-I/new src/inc", "/new src/a.c"]))
  assert_true(
    (Some(@compdb.remap_many(rows, rules, rebase_relative=true)) catch {
      _ => None
    })
    is None,
  )
}

///|
test "path aliases cannot bypass a more specific rule" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/old","file":"/old/build/../src/main.c","arguments":["cc"]},
      #| {"directory":"/old","file":"/old/./src/main.c","arguments":["cc"]},
      #| {"directory":"/old","file":"/old//src/main.c","arguments":["cc"]}]
    ),
  )
  let report = @compdb.plan_many(rows, [
    { from: "/old", to: "/new", },
    { from: "/old/src", to: "/source", },
  ])
  assert_eq(report.review.map(r => r.entry), [1, 2, 3])
}
