# 在 MoonBit 中使用 MoonCompDB

仓库根包 `LING71671/compdb` 只处理内存中的数据。读写文件由调用者负责。下面的示例可在本仓库运行 `moon test guide.mbt.md` 验证。

在其他 MoonBit 模块中，先运行 `moon add LING71671/compdb`，再把 `"LING71671/compdb"` 加入目标包 `moon.pkg` 的导入列表。[命令行程序](cmd/internal/cli/cli.mbt) 也通过 `@compdb` 调用这个包。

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
  let trace = @compdb.merge_report([debug, release, debug])
  assert_eq(trace.summary.records, 3)
  assert_eq(trace.summary.exact_repeats, 1)
  assert_eq(trace.entries[0].origins.map(o => o.input), [1, 3])
  assert_eq(trace.entries[1].origins.map(o => o.input), [2])
  let json = @compdb.encode(rows)
  assert_true(json.contains("\"tool_id\": 17"))
  let saved = @compdb.parse(json)
  assert_eq(saved[1].arguments, Some(["cc", "-O3", "app.c"]))
}
```

## 在编辑器中一次显示多条错误

如果只想检查记录结构，可使用 `parse_records`。返回数组与输入按位置对应，每项为 `Ok(Entry)` 或 `Err(String)`。JSON 语法错误、重复键或顶层不是数组时，函数会抛出错误。合并和迁移时继续使用 `parse`，避免遗漏无效记录。

```mbt check
///|
test "collect invalid rows without renumbering the valid ones" {
  let rows = @compdb.parse_records(
    (
      #|[{},{"directory":"src","file":"a.c","command":"cc a.c"},false]
    ),
  )
  let invalid = []
  for i, row in rows {
    if row is Err(_) {
      invalid.push(i + 1)
    }
  }
  assert_eq(invalid, [1, 3])
  assert_true(rows[1] is Ok({ file: "a.c", .. }))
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
  let ready = @compdb.plan(rows, old, dest, quoting~, details=true)
  assert_true(ready.review.is_empty())
  let edits = ready.changes[0].edits.unwrap()
  assert_eq(edits[1].argument, Some(4))
  assert_eq(edits[1].after, "/LIBPATH:D:/new root/lib")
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

## 让相对工作目录和搜索目录对应到实际位置

库只看到传入的字符串。读取多份数据库时，先把每份数据库的父目录传给 `resolve_directory`，再合并结果。`include_directories` 提取编译器显式指定的头文件搜索目录，返回参数编号、选项名和路径，方便调用者自己检查磁盘。

```mbt check
///|
test "use the database parent and inspect explicit search paths" {
  let row = @compdb.parse(
      (
        #|[{"directory":"build","file":"app.c","command":"cc -I 'generated files' app.c","tool_id":7}]
      ),
    )[0]
  let first = @compdb.resolve_directory(row, "/home/one")
  let second = @compdb.resolve_directory(row, "/home/two")
  assert_eq(@compdb.merge([[first], [second]]).length(), 2)
  assert_eq(@compdb.checked_source_path(first), "/home/one/build/app.c")
  let paths = @compdb.include_directories(first, quoting=@compdb.Posix)
  assert_eq(paths[0].argument, 3)
  assert_eq(paths[0].flag, "-I")
  assert_eq(paths[0].path, "/home/one/build/generated files")
  let editor = @compdb.clangd_entry(first)
  assert_true(@compdb.extension_keys(editor).is_empty())
  assert_eq(@compdb.extension_keys(first), ["tool_id"])
}
```

## 一次迁移多棵目录树

`parse_mappings` 读取映射数组，调用者也可以直接构造 `Array[@compdb.Mapping]`。每个原始路径只选目录边界匹配且最长的一条规则。预检和实际迁移应传入同一组映射与选项。

```mbt check
///|
test "move source and build independently and export a clangd copy" {
  let rows = @compdb.parse(
    (
      #|[{"directory":"build","file":"../src/a.c","arguments":["cc","-I../src/inc","-Igenerated","../src/a.c"],"tool_id":7}]
    ),
  )
  let rules = @compdb.parse_mappings(
    (
      #|[{"from":"/project","to":"/code"},{"from":"/project/build","to":"/cache/debug"}]
    ),
  )
  let database_dir = "/project"
  let rebase_relative = true
  let clangd = true
  let plan = @compdb.plan_many(
    rows,
    rules,
    database_dir~,
    rebase_relative~,
    clangd~,
    details=true,
  )
  assert_true(plan.review.is_empty())
  assert_eq(plan.changes[0].fields, [
    "directory", "file", "arguments", "tool_id",
  ])
  let output = @compdb.remap_many(
    rows,
    rules,
    database_dir~,
    rebase_relative~,
    clangd~,
  )
  assert_eq(output[0].directory, "/cache/debug")
  assert_eq(output[0].file, "/code/src/a.c")
  assert_eq(
    output[0].arguments,
    Some(["cc", "-I/code/src/inc", "-Igenerated", "/code/src/a.c"]),
  )
  assert_true(@compdb.extension_keys(output[0]).is_empty())
  assert_eq(@compdb.extension_keys(rows[0]), ["tool_id"])
}
```

`database_dir` 需要绝对路径。`rebase_relative=true` 只按路径分量计算新位置，无法判断符号链接指向哪里。默认保留扩展字段。仅在生成只接受标准字段的工具副本时传入 `clangd=true`。如果一条记录同时含有 `command` 和 `arguments`，先指定 `quoting` 校验两者。
