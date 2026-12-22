///|
test "each relative working directory is anchored at its own database" {
  let rows = @compdb.parse(
    (
      #|[{"directory":".","file":"a.c","arguments":["cc","a.c"],"metadata":{"id":3}},
      #| {"directory":"../build","file":"../src/a.c","command":"cc ../src/a.c"},
      #| {"directory":"D:\\out","file":"a.c","arguments":["cc","a.c"]}]
    ),
  )
  let first = @compdb.resolve_directory(rows[0], "C:\\first")
  let second = @compdb.resolve_directory(rows[0], "C:/second")
  assert_eq(@compdb.source_path(first), "C:/first/a.c")
  assert_eq(@compdb.merge([[first, second]]).length(), 2)
  assert_eq(rows[0].directory, ".")
  assert_true(@compdb.encode([first]).contains("\"metadata\""))
  let parent = @compdb.resolve_directory(rows[1], "/home/data/link")
  assert_eq(parent.directory, "/home/data/link/../build")
  assert_eq(parent.command, rows[1].command)
  assert_eq(@compdb.resolve_directory(rows[2], "/tmp").directory, "D:\\out")
  for bad in ["", " ", "a\u0000b"] {
    assert_true(
      (Some(@compdb.resolve_directory(rows[0], bad)) catch { _ => None })
      is None,
    )
  }
}

///|
test "a real path component and attached or split paths can move" {
  let source =
    #|[{"file":"/work/src/a.c","directory":"/work/build","output":"/work/obj/a.o","arguments":["cc","-I/work/inc","-I/work-old/inc","-DNAME=/work/raw","--sysroot=/work/sys","-isystem","/work/sys/inc","/work/src/a.c"]}]
  let db = @compdb.parse(source)
  let moved = @compdb.remap(db, "/work/", "/new dir/")
  assert_eq(
    moved[0].arguments,
    Some([
      "cc", "-I/new dir/inc", "-I/work-old/inc", "-DNAME=/work/raw", "--sysroot=/new dir/sys",
      "-isystem", "/new dir/sys/inc", "/new dir/src/a.c",
    ]),
  )
  assert_eq(moved[0].output, Some("/new dir/obj/a.o"))
  assert_eq(moved[0].directory, "/new dir/build")
  assert_eq(@compdb.source_path(moved[0]), "/new dir/src/a.c")
  assert_eq(db[0].directory, "/work/build")
  assert_true(@compdb.encode(db).contains("/work/build"))
}

///|
test "do not guess shell quoting" {
  let db = @compdb.parse(
    (
      #|[{"directory":"/work","file":"a.c","command":"cc '/work/a.c'"}]
    ),
  )
  assert_true(
    (Some(@compdb.remap(db, "/work", "/other")) catch { _ => None }) is None,
  )
  assert_eq(@compdb.source_path(db[0]), "/work/a.c")
}

///|
test "Windows paths and relative compiler operands" {
  let db = @compdb.parse(
    (
      #|[{"directory":"D:\\repo\\build","file":"..\\src\\main.cc","arguments":["cl","/ID:\\repo\\inc","..\\src\\main.cc"]}]
    ),
  )
  let moved = @compdb.remap(db, "D:\\repo", "F:\\new")
  assert_eq(
    moved[0].arguments,
    Some(["cl", "/IF:/new/inc", "..\\src\\main.cc"]),
  )
  assert_eq(moved[0].directory, "F:/new/build")
}

///|
test "plan and remap validate both prefixes even with no records" {
  for
    invalid in [
      "", "relative", "/", "C:\\", "D:relative", "/a/./b", "/a/../b", "/a\u0000b",
    ] {
    for (old, dest) in [(invalid, "/new"), ("/old", invalid)] {
      assert_true(
        (Some(@compdb.plan([], old, dest)) catch { _ => None }) is None,
      )
      assert_true(
        (Some(@compdb.remap([], old, dest)) catch { _ => None }) is None,
      )
    }
  }
  assert_eq(@compdb.plan([], "/old", "D:\\new\\").records, 0)
  assert_eq(@compdb.remap([], "/old", "D:\\new\\").length(), 0)
}

///|
test "linker search directories move without changing flag spelling or similar prefixes" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"C:/build","file":"a.c","command":"cl a.c /link /LIBPATH:\"C:\\Work Area\\lib\" /libpath:\"C:/Work Area\" /LibPath:\"C:/Work Area-old/lib\""}]
    ),
  )
  let moved = @compdb.remap(
    rows,
    "C:/Work Area",
    "D:/new root",
    quoting=@compdb.Windows,
  )
  assert_eq(
    moved[0].arguments,
    Some([
      "cl", "a.c", "/link", "/LIBPATH:D:/new root/lib", "/libpath:D:/new root", "/LibPath:C:/Work Area-old/lib",
    ]),
  )
}

///|
test "prefix maps relocate the source and preserve the recorded replacement" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/build","file":"a.c","arguments":["cc","-fdebug-prefix-map=/work=/src","-ffile-prefix-map=/work/src=/work/reported","-fmacro-prefix-map=/work/include=","-fdebug-prefix-map=/work-old=/work","-ffile-prefix-map=../work=/work/display","a.c"]}]
    ),
  )
  let report = @compdb.plan(rows, "/work", "/new root")
  assert_eq(report.review.length(), 0)
  assert_eq(report.changes.length(), 1)
  assert_eq(report.changes[0].fields, ["arguments"])
  let moved = @compdb.remap(rows, "/work", "/new root")
  assert_eq(
    moved[0].arguments,
    Some([
      "cc", "-fdebug-prefix-map=/new root=/src", "-ffile-prefix-map=/new root/src=/work/reported",
      "-fmacro-prefix-map=/new root/include=", "-fdebug-prefix-map=/work-old=/work",
      "-ffile-prefix-map=../work=/work/display", "a.c",
    ]),
  )
}

///|
test "a repeated directory name in relative operands does not imply an absolute path" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/build","file":"../work/a.c","arguments":["../work/bin/cc","-I../work/inc","-isystem","vendor/work/headers","-L./work","@../work/args","../work/a.c","-o","obj/work/a.o"]}]
    ),
  )
  let report = @compdb.plan(rows, "/work", "/new")
  assert_eq(report.unchanged, 1)
  assert_eq(report.review.length(), 0)
  assert_eq(
    @compdb.encode(@compdb.remap(rows, "/work", "/new")),
    @compdb.encode(rows),
  )
}

///|
test "unknown embedded options and paths escaping the prefix still block the entire remap" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/work","file":"ok.c","arguments":["cc","-I/work/inc"]},
      #| {"directory":"/work","file":"a.c","arguments":["cc","--custom=/work/src"]},
      #| {"directory":"/work","file":"b.c","arguments":["cc","/CUSTOM:/work/src"]},
      #| {"directory":"/work","file":"c.c","arguments":["cc","-fdebug-prefix-map=/work/../out=/src"]},
      #| {"directory":"/work","file":"d.c","arguments":["cc","/LIBPATH:/work/../lib"]},
      #| {"directory":"/work","file":"e.c","arguments":["cc","-fdebug-prefix-map=/work=x=/src"]},
      #| {"directory":"/work","file":"f.c","arguments":["cc","-Wl,-rpath,/work,-s"]},
      #| {"directory":"/work","file":"g.c","arguments":["cc","-option=/work/extra"]},
      #| {"directory":"/work","file":"h.c","arguments":["cc","/UNKNOWN:/work/extra"]}]
    ),
  )
  let report = @compdb.plan(rows, "/work", "/new")
  assert_eq(report.changes.length(), 1)
  assert_eq(report.review.map(issue => issue.entry), [2, 3, 4, 5, 6, 7, 8, 9])
  for issue in report.review {
    assert_true(issue.reason.contains("argument 2"))
  }
  assert_true(
    (Some(@compdb.remap(rows, "/work", "/new")) catch { _ => None }) is None,
  )
}

///|
test "a POSIX prefix does not match an unrelated drive, absolute path or macro" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/build","file":"a.c","arguments":["cc","C:/work/src/a.c","D:\\dir\\work\\a.obj","/opt/work/include","/DROOT=C:/work/raw","/DVALUE=/work/name","/I../work/headers","/LIBPATH:../work/lib"]}]
    ),
  )
  let report = @compdb.plan(rows, "/work", "/new")
  assert_eq(report.unchanged, 1)
  assert_eq(report.review.length(), 0)
}

///|
test "a Windows prefix map preserves separators and case on the recorded side" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"C:/build","file":"a.c","arguments":["cc","-ffile-prefix-map=C:\\Work Area\\src=C:\\Work Area\\shown","-fdebug-prefix-map=C:/work area=/other"]}]
    ),
  )
  let moved = @compdb.remap(rows, "C:/Work Area", "D:/new")
  assert_eq(
    moved[0].arguments,
    Some([
      "cc", "-ffile-prefix-map=D:/new/src=C:\\Work Area\\shown", "-fdebug-prefix-map=C:/work area=/other",
    ]),
  )
  let blocked = @compdb.plan(rows, "C:/Work Area", "D:/a=b")
  assert_eq(blocked.review.length(), 1)
  assert_true(blocked.review[0].reason.contains("argument 2"))
}

///|
test "path list separators matter only at the selected directory boundary" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/build","file":"a.c","arguments":["cc","../work/a,b.c","-I../work/v=2","-Ivendor/work/a,b","@../work/other,args","/opt/work/a,b.c","-fdebug-prefix-map=/work-old=a=b"]},
      #| {"directory":"/build","file":"b.c","arguments":["cc","-Wl,-rpath,/work:/vendor"]},
      #| {"directory":"/build","file":"c.c","arguments":["cc","--paths=/vendor;/work;/third"]}]
    ),
  )
  let report = @compdb.plan(rows, "/work", "/new")
  assert_eq(report.unchanged, 1)
  assert_eq(report.review.map(issue => issue.entry), [2, 3])
}
