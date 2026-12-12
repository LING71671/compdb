///|
test "merge exact repeats but not flag variants" {
  let first =
    #|[{"directory":"/a","file":"x.c","arguments":["cc","-O0","x.c"],"custom":9}]
  let second =
    #|[{"file":"x.c","directory":"/a","custom":9,"arguments":["cc","-O0","x.c"]},
    #| {"file":"x.c","directory":"/a","arguments":["cc","-O2","x.c"],"output":"x.o"}]
  let merged = @compdb.merge([@compdb.parse(first), @compdb.parse(second)])
  assert_eq(merged.length(), 2)
  assert_eq(merged[1].output, Some("x.o"))
  assert_true(@compdb.encode(merged).contains("\"custom\": 9"))
  assert_eq(
    @compdb.parse(@compdb.encode(merged))[0].arguments,
    Some(["cc", "-O0", "x.c"]),
  )
}

///|
test "retain shell form verbatim" {
  let db = @compdb.parse(
    (
      #|[{"directory":"a b","file":"foo.cc","command":"c++ -DNAME='x y' foo.cc"}]
    ),
  )
  assert_eq(db[0].command, Some("c++ -DNAME='x y' foo.cc"))
}

///|
test "malformed databases fail before merge" {
  for
    invalid in [
      "{}", "[false]", "[{}]", "[{\"file\":\"f\",\"directory\":\"d\",\"arguments\":[]}]",
      "[{\"file\":\"f\",\"directory\":\"d\",\"arguments\":[1]}]",
    ] {
    assert_true((Some(@compdb.parse(invalid)) catch { _ => None }) is None)
  }
}
