///|
test "tolerate only an initial byte order mark in database and map files" {
  let rows = @compdb.parse(
    "\uFEFF[{\"directory\":\".\",\"file\":\"a\uFEFF.c\",\"arguments\":[\"cc\",\"a.c\"]}]",
  )
  assert_eq(rows[0].file, "a\uFEFF.c")
  assert_eq(@compdb.parse_records("\uFEFF[]").length(), 0)
  assert_eq(
    @compdb.parse_mappings("\uFEFF[{\"from\":\"/src\",\"to\":\"/dst\"}]")[0].to,
    "/dst",
  )
  for bad in ["\uFEFF\uFEFF[]", " \uFEFF[]"] {
    assert_true((Some(@compdb.parse(bad)) catch { _ => None }) is None)
  }
}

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
      "[{\"file\":\"f\",\"directory\":\"d\",\"arguments\":[1]}]", "[{\"file\":\"f\",\"directory\":\"d\",\"arguments\":true}]",
      "[{\"file\":\"f\",\"directory\":\"d\"}]",
    ] {
    assert_true((Some(@compdb.parse(invalid)) catch { _ => None }) is None)
  }
}

///|
test "reject duplicate keys, blank executables and embedded NULs" {
  for
    invalid in [
      (
        #|[{"directory":"/a","file":"a.c","file":"b.c","command":"cc a.c"}]
      ),
      (
        #|[{"directory":"/a","file":"a.c","arguments":["  ","a.c"]}]
      ),
      (
        #|[{"directory":"/a","file":"a\u0000.c","command":"cc a.c"}]
      ),
      (
        #|[{"directory":"/a","file":"a.c","arguments":["cc","a\u0000.c"]}]
      ),
    ] {
    assert_true((Some(@compdb.parse(invalid)) catch { _ => None }) is None)
  }
}

///|
test "merge retains distinct integer IDs beyond double precision" {
  let db = @compdb.parse(
    (
      #|[{"directory":"/a","file":"a.c","arguments":["cc","","a.c"],"tool":{"id":9007199254740992}},
      #| {"directory":"/a","file":"a.c","arguments":["cc","","a.c"],"tool":{"id":9007199254740993}}]
    ),
  )
  let merged = @compdb.merge([db, db])
  assert_eq(merged.length(), 2)
  assert_true(@compdb.encode([merged[0]]).contains("9007199254740992"))
  assert_true(@compdb.encode([merged[1]]).contains("9007199254740993"))
  assert_eq(merged[1].arguments, Some(["cc", "", "a.c"]))
}

///|
test "merge ignores nested object order but preserves arrays and the first representation" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"/work","file":"a.c","arguments":["cc","-g"],"tool":{"mode":"dev","steps":[{"z":1,"a":2},3]}},
      #| {"directory":"/work","file":"a.c","arguments":["cc","-g"],"tool":{"steps":[{"a":2,"z":1},3],"mode":"dev"}},
      #| {"directory":"/work","file":"a.c","arguments":["cc","-g"],"tool":{"steps":[3,{"a":2,"z":1}],"mode":"dev"}},
      #| {"directory":"/work","file":"a.c","arguments":["cc","-O3"],"tool":{"mode":"dev","steps":[{"z":1,"a":2},3]}}]
    ),
  )
  let merged = @compdb.merge([rows, rows])
  assert_eq(merged.length(), 3)
  assert_eq(@compdb.encode(merged), @compdb.encode([rows[0], rows[2], rows[3]]))
  let report = @compdb.stats(rows)
  assert_eq(report.unique_commands, 3)
  assert_eq(report.exact_repeats, 1)
  assert_eq(report.files_with_variants, ["/work/a.c"])
}

///|
test "per-record validation retains positions while strict parsing rejects the database" {
  let input =
    #|[{},{"directory":"src","file":"a.c","arguments":["cc","a.c"]},
    #| {"directory":"build","file":"b.c","arguments":["cc",false]},null]
  let records = @compdb.parse_records(input)
  assert_eq(records.length(), 4)
  assert_true(records[0] is Err("expected a non-empty string in directory"))
  assert_true(records[1] is Ok({ file: "a.c", .. }))
  assert_true(records[2] is Err("argument 2: expected a string without NUL"))
  assert_true(records[3] is Err("expected a command object"))
  assert_true((Some(@compdb.parse(input)) catch { _ => None }) is None)
}

///|
test "invalid documents do not produce partial validation results" {
  for source in ["[", "{}", "[{\"file\":\"a.c\",\"file\":\"b.c\"}]"] {
    assert_true(
      (Some(@compdb.parse_records(source)) catch { _ => None }) is None,
    )
  }
  assert_true(@compdb.parse_records("[]").is_empty())
}
