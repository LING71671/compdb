///|
test "CMake Windows command with attached quoted includes and an empty argument" {
  let command =
    #|"C:\Program Files\LLVM\clang.exe" -I"D:\src dir\include" "" "a b\\" -DNAME=\"demo\" -c D:\src\app.c
  assert_eq(@compdb.split_command(command, @compdb.Windows), [
    "C:\\Program Files\\LLVM\\clang.exe", "-ID:\\src dir\\include", "", "a b\\",
    "-DNAME=\"demo\"", "-c", "D:\\src\\app.c",
  ])
  let doubled =
    #|cl "one""two" "" x.c
  assert_eq(@compdb.split_command(doubled, @compdb.Windows), [
    "cl", "one\"two", "", "x.c",
  ])
}

///|
test "POSIX words join fragments but keep quoted metacharacters literal" {
  let command =
    #|cc -I'/tmp/two words' -DNAME="a b" '' a\ b.c 'literal$' "x\y"
  assert_eq(@compdb.split_command(command, @compdb.Posix), [
    "cc", "-I/tmp/two words", "-DNAME=a b", "", "a b.c", "literal$", "x\\y",
  ])
}

///|
test "reject malformed and non-literal shell commands" {
  for
    bad in [
      "", "  ", "cc \"unfinished", "cc a && cc b", "cc > out", "cc\ncc", "CC=cc make",
    ] {
    for style in [@compdb.Posix, @compdb.Windows] {
      assert_true(
        (Some(@compdb.split_command(bad, style)) catch { _ => None }) is None,
      )
    }
  }
  for bad in ["cc $var", "cc *.c", "cc $(tool)", "cc x\\", "cc 'unfinished"] {
    assert_true(
      (Some(@compdb.split_command(bad, @compdb.Posix)) catch { _ => None })
      is None,
    )
  }
}

///|
test "normalizing checks competing representations and preserves custom fields" {
  let data = @compdb.parse(
    (
      #|[{"directory":"/old","file":"x.c","command":"cc x.c","arguments":["cc","x.c"],"extra":true},
      #| {"directory":"/old","file":"y.c","command":"cc y.c","arguments":["cc","x.c"]}]
    ),
  )
  let entry = @compdb.normalize_entry(data[0], @compdb.Posix)
  assert_eq(entry.command, None)
  assert_eq(data[0].command, Some("cc x.c"))
  assert_true(@compdb.encode([entry]).contains("\"extra\": true"))
  assert_true(
    (Some(@compdb.normalize_entry(data[1], @compdb.Posix)) catch { _ => None })
    is None,
  )
}
