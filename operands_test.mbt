///|
test "search paths use the value's one-based argument number" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/work/build","file":"a.c","arguments":[
      #| "cc","-Iinc","-I","../src/inc","-isystem","/usr/include","-iquotequoted",
      #| "-idirafter","generated","-F/frameworks","-iframework","System","-imsvc/sdk",
      #| "-D","-Iignored","-U","-Ialso-ignored","-I-","-include","file.h",
      #| "-o","a.o","@args.rsp","a.c","--","-Inot-an-option"]}]
    ),
  )
  let paths = @compdb.include_directories(rows[0])
  assert_eq(paths.map(p => p.argument), [2, 4, 6, 7, 9, 10, 12, 13])
  assert_eq(paths.map(p => p.flag), [
    "-I", "-I", "-isystem", "-iquote", "-idirafter", "-F", "-iframework", "-imsvc",
  ])
  assert_eq(paths.map(p => p.path), [
    "/work/build/inc", "/work/build/../src/inc", "/usr/include", "/work/build/quoted",
    "/work/build/generated", "/frameworks", "/work/build/System", "/sdk",
  ])
}

///|
test "include checks share normalization and never split opaque commands implicitly" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"C:\\work\\out","file":"a.c","command":"cl /I\"C:\\Program Files\\SDK\" /external:I \"..\\third party\" /D \"-Ifake\" a.c"},
      #| {"directory":"C:/work","file":"a.c","command":"cl a.c","arguments":["cl","/Iextra","a.c"]},
      #| {"directory":"/work","file":"a.c","arguments":["cc","-I",""]},
      #| {"directory":"/work","file":"a.c","arguments":["cc","-I=system"]}]
    ),
  )
  assert_true(
    (Some(@compdb.include_directories(rows[0])) catch { _ => None }) is None,
  )
  let paths = @compdb.include_directories(rows[0], quoting=@compdb.Windows)
  assert_eq(paths.map(p => p.argument), [2, 4])
  assert_eq(paths.map(p => p.path), [
    "C:/Program Files/SDK", "C:/work/out/../third party",
  ])
  for row in rows[1:] {
    assert_true(
      (Some(@compdb.include_directories(row, quoting=@compdb.Windows)) catch {
        _ => None
      })
      is None,
    )
  }
}

///|
test "separate macros and the end-of-options marker protect flag-shaped literals" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/build","file":"a.c","arguments":["cc","-D","-I/old/one","-U","/old/unused","-I/old/inc","--","-I/old/literal","/old/a.c"]}]
    ),
  )
  let migrated = @compdb.remap(rows, "/old", "/new")
  assert_eq(
    migrated[0].arguments,
    Some([
      "cc", "-D", "-I/old/one", "-U", "/old/unused", "-I/new/inc", "--", "-I/old/literal",
      "/new/a.c",
    ]),
  )
}

///|
test "MSVC linker options preserve case and do not introduce include directories" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"C:/src","file":"x.c","arguments":[
      #| "cl","/Iinc","x.c","/LiNk","/INCREMENTAL","/IMPLIB:C:\\src\\out.lib",
      #| "/PDB:C:/src/a.pdb","/out:C:/src/app.exe","/LiBpAtH:C:/src/lib","@C:/src/link.rsp"]},
      #| {"directory":"C:/src","file":"x.c","arguments":["cl","x.c","/link","/CUSTOM:C:/src/file"]}]
    ),
  )
  let paths = @compdb.include_directories(rows[0])
  assert_eq(paths.map(p => p.path), ["C:/src/inc"])
  assert_eq(paths.map(p => p.argument), [2])
  let moved = @compdb.remap([rows[0]], "C:/src", "D:/target")
  assert_eq(
    moved[0].arguments,
    Some([
      "cl", "/Iinc", "x.c", "/LiNk", "/INCREMENTAL", "/IMPLIB:D:/target/out.lib",
      "/PDB:D:/target/a.pdb", "/out:D:/target/app.exe", "/LiBpAtH:D:/target/lib",
      "@D:/target/link.rsp",
    ]),
  )
  let report = @compdb.plan(rows, "C:/src", "D:/target")
  assert_eq(report.review.map(r => r.entry), [2])
  assert_true(report.review[0].reason.contains("argument 4"))
}

///|
test "separate toolchain paths and stdout are distinct from sysroot search placeholders" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/work","file":"a.c","arguments":["cc","--sysroot","/work","-resource-dir","/work/tools","-o","-","a.c"]},
      #| {"directory":"/work","file":"a.c","arguments":["cc","-I=relative","a.c"]},
      #| {"directory":"/work","file":"a.c","arguments":["cc","-I=/work/inc","a.c"]}]
    ),
  )
  let report = @compdb.plan(rows, "/work", "/new")
  assert_eq(report.review.map(r => r.entry), [3])
  let moved = @compdb.remap([rows[0], rows[1]], "/work", "/new")
  assert_eq(
    moved[0].arguments,
    Some([
      "cc", "--sysroot", "/new", "-resource-dir", "/new/tools", "-o", "-", "a.c",
    ]),
  )
  assert_eq(moved[1].arguments, rows[1].arguments)
  let split = @compdb.plan_many(
    rows,
    [{ from: "/work", to: "/new", }],
    rebase_relative=true,
  )
  assert_eq(split.review.map(r => r.entry), [2, 3])
}
