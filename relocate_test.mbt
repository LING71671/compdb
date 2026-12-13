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
