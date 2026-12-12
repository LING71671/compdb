///|
test "the same relative file in different working directories is distinct" {
  let db = @compdb.parse(
    (
      #|[{"directory":"/home/a","file":"a.c","command":"cc a.c"},
      #| {"directory":"/home/a","file":"a.c","command":"cc a.c"},
      #| {"directory":"/home/a","file":"a.c","command":"cc -O2 a.c"},
      #| {"directory":"/home/b","file":"a.c","command":"cc a.c"}]
    ),
  )
  let stats = @compdb.stats(db)
  assert_eq(stats.unique_commands, 3)
  assert_eq(stats.exact_repeats, 1)
  assert_eq(stats.source_files, 2)
  assert_eq(stats.files_with_variants, ["/home/a/a.c"])
}
