# 在 MoonBit 中使用 MoonCompDB

仓库根包 `LING71671/compdb` 只处理内存中的数据。读写文件由调用者负责。下面的示例可在本仓库运行 `moon test guide.mbt.md` 验证。

同一工作区内的其他包可在 `moon.pkg` 的导入列表中加入 `"LING71671/compdb"`，通过 `@compdb` 调用。命令行程序 [cmd/main](cmd/main/main.mbt) 也使用这个包。

## 合并构建配置

`parse` 检查每条记录并保留扩展字段。遇到无效记录时，错误信息中的编号从 1 开始。这里重复输入了 Debug 数据库，合并后仍有两种配置。

```mbt check
///|
test "merge two configurations and round-trip the database" {
  let debug = @compdb.parse(
    (
      #|[{"directory":"/work","file":"app.c","arguments":["cc","-g","app.c"],"tool_id":17}]
    ),
  )
  let release = @compdb.parse(
    (
      #|[{"directory":"/work","file":"app.c","arguments":["cc","-O3","app.c"]}]
    ),
  )
  let rows = @compdb.merge([debug, release, debug])
  let report = @compdb.stats(rows)
  assert_eq(report.records, 2)
  assert_eq(report.files_with_variants, ["/work/app.c"])
  let json = @compdb.encode(rows)
  assert_true(json.contains("\"tool_id\": 17"))
  let saved = @compdb.parse(json)
  assert_eq(saved[1].arguments, Some(["cc", "-O3", "app.c"]))
}
```

## 预检并迁移带空格的工作区

先看 `plan` 返回的 `review`。示例中的命令来自 Windows。指定引号规则后，工具能把整段命令拆成参数，并保留路径中的空格。实际调用时，如果仍有复核项，应先展示每项的 `entry`、`file` 和 `reason`，等用户处理完再迁移。

```mbt check
///|
test "review a Windows command before moving the tree" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"C:/Work Area","file":"app.c","command":"cl app.c /link /LIBPATH:\"C:/Work Area/lib\""}]
    ),
  )
  let old = "C:/Work Area"
  let dest = "D:/new root"
  let initial = @compdb.plan(rows, old, dest)
  assert_eq(initial.review.map(issue => issue.entry), [1])
  let quoting = @compdb.Windows
  let ready = @compdb.plan(rows, old, dest, quoting~)
  assert_true(ready.review.is_empty())
  let moved = @compdb.remap(rows, old, dest, quoting~)
  assert_eq(@compdb.source_path(moved[0]), "D:/new root/app.c")
  assert_eq(
    moved[0].arguments,
    Some(["cl", "app.c", "/link", "/LIBPATH:D:/new root/lib"]),
  )
  assert_eq(moved[0].command, None)
  assert_eq(rows[0].directory, old)
}
```

如果只想得到参数数组，可以用 `normalize_entry` 处理一条记录，或用 `split_command` 拆分一段命令。两者都需要显式给出 `@compdb.Windows` 或 `@compdb.Posix`，不会启动编译器。
