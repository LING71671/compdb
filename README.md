# MoonCompDB · Clang 编译数据库合并与迁移

将 Debug 和 Release 构建目录下的 `compile_commands.json` 合并为一份供 clangd 使用的数据库，保留同一文件的不同编译配置。迁移工作区时，可先查看每条记录要改的字段和阻碍迁移的原因，再生成新的数据库。

## 安装

用 MoonBit 工具链从 [Mooncakes](https://mooncakes.io/docs/LING71671/compdb) 安装命令行程序。安装完成后，在包含编译数据库的目录中运行以下命令。

```sh
moon install LING71671/compdb/cmd/mooncompdb@0.1.0
mooncompdb --help
mooncompdb check compile_commands.json --files --json
```

要在自己的 MoonBit 模块中调用库，请运行 `moon add LING71671/compdb`。[使用指南](https://github.com/LING71671/compdb/blob/main/guide.mbt.md)展示了如何解析记录、合并配置和预检迁移。

## 从源码运行示例

模块 `LING71671/compdb`。已用 MoonBit 1.0.0-rc1 在 Windows 和 Linux 上验证 Wasm 与原生后端。在项目根目录运行以下命令，输出重定向请使用新路径。

```sh
moon run cmd/main -- check examples/local.json --files
moon run cmd/main -- merge examples/debug.json examples/release.json examples/debug.json
moon run cmd/main -- remap examples/debug.json /work /newroot
moon run cmd/main -- stats examples/debug.json
moon run cmd/main -- plan examples/cmake-windows.json 'C:/Work Area' 'D:/workspace'
moon run cmd/main -- plan examples/cmake-windows.json 'C:/Work Area' 'D:/workspace' --syntax windows
moon run cmd/main -- remap examples/cmake-windows.json 'C:/Work Area' 'D:/workspace' --syntax windows
moon run cmd/main -- normalize examples/cmake-windows.json --syntax windows
```

第一条检查一个确实存在的源文件。合并命令得到两条记录，分别含 `-g` 和 `-O3`。迁移命令同步调整工作目录、输入、输出和 `-I` 包含目录。`normalize` 只将命令字符串转换为参数数组。

已经安装命令行程序时，可以把示例中的 `moon run cmd/main --` 换成 `mooncompdb`。两个入口共用同一套实现。库的示例会随 `moon test` 一起运行。

## 排查 clangd 索引失败

检查本机文件时加上 `--files`。每条记录单独使用自己的 `directory`，所以 Debug 目录下同名的文件不会掩盖 Release 目录里缺失的文件。下面的示例刻意缺少第二条记录所需的 `generated.c`。

```sh
moon run cmd/main -- check examples/missing.json --files --json
```

此命令的预期退出码是 1。加上 `--json` 后，即使检查失败也会在标准输出得到完整报告，便于构建脚本一次展示所有问题。

```json
{
  "database": "examples/missing.json",
  "records": 2,
  "issues": [
    {
      "entry": 2,
      "code": "missing_file",
      "path": "examples/generated.c",
      "reason": "source file not found"
    }
  ]
}
```

`entry` 从 1 开始，保留原始位置。脚本可使用 `code` 分类。记录结构错误为 `invalid_entry`，文件系统检查会区分 `missing_directory`、`not_directory`、`missing_file`、`not_regular_file` 和 `path_error`。整份输入无法读取或解析时，报告中会出现 `read_error` 或 `invalid_database`，省略 `records` 和 `entry`。检查通过时，`issues` 为空，退出码为 0。

## 如何读迁移预检报告

以 `examples/cmake-windows.json` 为例。第一次运行 `plan` 时，第 1 条记录的 `command` 含旧路径，工具需要知道如何拆分带空格的参数。此时 `plan` 成功返回报告，`review` 中仍有一项。脚本应检查 `review` 是否为空，单看退出码无法判断能否迁移。

这个示例使用 Windows 引号规则。加上 `--syntax windows` 再运行 `plan`，得到以下结果。

```json
{
  "records": 2,
  "unchanged": 1,
  "changes": [
    {
      "entry": 1,
      "file": "C:/Work Area/app.c",
      "fields": ["directory", "file", "output", "arguments", "command"]
    }
  ],
  "review": []
}
```

`changes` 中的 `file` 是迁移前的文件名。`fields` 同时列出 `arguments` 和 `command`，表示本例会新增参数数组并移除命令字符串。按相同参数运行 `remap` 后，第 1 条记录的源文件变为 `D:/workspace/app.c`，第 2 条仍在 `C:/third-party` 下。

### 核对每处路径改动

在 `plan` 后加上 `--details`，可以检查实际会写出的路径。

```sh
moon run cmd/main -- plan examples/cmake-windows.json 'C:/Work Area' 'D:/workspace' --syntax windows --details
```

每条变更会多出一个 `edits` 数组。例如，下面这项给出了头文件搜索目录的变化。

```json
{
  "field": "arguments",
  "argument": 2,
  "before": "-IC:/Work Area/include",
  "after": "-ID:/workspace/include"
}
```

参数编号从 1 开始，编译器算第 1 项。只转换命令格式且路径均未改变时，`edits` 为空。需要复核的记录只列在 `review` 中，避免展示未完成的改动。

### 哪些参数会变化

下表每行都是拆分后的单个参数。假设将 `/work` 迁到 `/new`。

| 输入 | 迁移结果 | 原因 |
| --- | --- | --- |
| `-I/work/include` | `-I/new/include` | 头文件搜索目录随工程移动 |
| `-I../work/include` | 保持原值 | 这是相对目录 |
| `-I/work-old/include` | 保持原值 | 未命中目录边界 |
| `-DROOT=/work/data` | 保持原值 | 宏值是程序数据 |
| `-fdebug-prefix-map=/work=/src` | `-fdebug-prefix-map=/new=/src` | 只迁移构建所用的源路径 |
| `--custom=/work/src` | 列入 `review` | 工具无法确定选项的含义 |

对 [GCC 前缀映射](https://gcc.gnu.org/onlinedocs/gcc/Debugging-Options.html) 和 [Clang 的同类选项](https://clang.llvm.org/docs/ClangCommandLineReference.html)，支持 `-fdebug-prefix-map`、`-ffile-prefix-map`、`-fmacro-prefix-map`。右侧写入产物的名称保持原值。涉及旧路径的映射如果有多余的 `=`，或新目录会引入额外的 `=`，工具会要求复核。

Windows 下也会改写 [`/LIBPATH:` 链接器搜索目录](https://learn.microsoft.com/en-us/cpp/build/reference/libpath-additional-libpath)。例如 `/LIBPATH:C:/Work Area/lib` 迁移后为 `/LIBPATH:D:/workspace/lib`。选项名保留原有大小写，目录匹配仍区分大小写。

## 行为与边界

- 按 Clang 记录结构检查字段及编译器参数。`check --files` 额外检查工作目录和普通文件。按 [Clang 的路径规则](https://clang.llvm.org/docs/JSONCompilationDatabase.html#format)，相对的 `directory` 以数据库文件所在目录为准，相对的 `file` 再从该工作目录查找。通过符号链接打开数据库时使用链接所在目录。
- 合并按首次出现的顺序保留记录。比较时忽略各层 JSON 对象的键顺序，包括自定义字段中的嵌套对象。数组顺序、编译参数、输出文件和扩展字段的值都参与比较。`stats` 按拼出的源文件路径计数，未解析符号链接。
- `plan` 会列出变更、未变记录数和需人工复核的条目，编号从 1 开始。检查 `review` 即可知道还有哪些记录需要处理。`remap` 遇到任何阻塞项时不输出数据库，成功时将 JSON 写到标准输出。两个命令都不会执行编译命令或修改输入文件。
- `--syntax` 指的是生成数据库的机器所用的引号规则，可以选择 `windows` 或 `posix`。指定后会将 `command` 转为 `arguments`，若两者共存则先核对一致性。未指定时把命令当作不透明文本。遇到需要改写的命令请显式给出语法，复杂 shell 脚本应由构建系统直接导出参数数组。
- 新旧前缀都应是根目录以下的绝对路径，不能包含 `.` 或 `..` 路径分量。前缀匹配区分大小写，有目录边界。支持盘符、绝对路径、`-I`、`-isystem`、`--sysroot=` 等常见选项。可改写 `@` 后的响应文件路径，但不读其内容。无法确定如何处理的内嵌绝对路径会列入复核。
- 分开写的宏定义（如 `-D ROOT=/work/data`）也保留原值。复核原因中 `argument 3` 表示参数数组的第三项，编译器名称算第一项。

完整命令帮助可用 `moon run cmd/main -- --help` 查看。无效参数或输入返回非零退出码。除 `check --json` 的结构化报告外，错误写入标准错误流。

## 如何验证

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

验证脚本需要 Python 3.9+、CMake、Ninja 和 C 编译器。它在含空格的目录中生成 Debug 和 Release 两份真实编译数据库，核对合并、预检、包含目录和前缀映射，移除原始源文件后再次检查迁移结果。日常使用无需 Python。

脚本还会对照 1,452 组路径用例，检查 `plan` 报告与 `remap` 输出是否都符合预期。用例包括中文目录、盘符、相似前缀和相对路径。命令拆分另用 `shlex.join` 和 `subprocess.list2cmdline` 验证 160 组参数。

如果已安装 clangd，可运行 `python tests/verify_cli.py --clangd`，也可以在 `--clangd` 后给出可执行文件路径。脚本会让 clangd 读取新目录中的数据库并解析 `app.c`。此时 `app.h` 只存在于迁移后的包含目录。

要验证原生版本，可继续运行以下命令。若工具链输出路径不同，请以构建时打印的路径为准。

```powershell
moon test --target native --deny-warn
moon build --target native --release --deny-warn
python tests/verify_cli.py --binary ./_build/native/release/build/cmd/mooncompdb/mooncompdb.exe
```

[GitHub Actions 工作流](https://github.com/LING71671/compdb/actions/workflows/ci.yml) 在推送到 `main` 或发起拉取请求时，分别在 Ubuntu 和 Windows 上检查格式、公开接口、Wasm 测试及原生测试，并对两种构建产物运行验证脚本。

### 用 zlib 复现双配置迁移

准备 Python 3.12+ 和 [zlib 1.3.1 发布页](https://github.com/madler/zlib/releases/tag/v1.3.1)中的 `zlib-1.3.1.tar.xz`。完成上面的 Wasm 构建后运行以下命令。脚本先核对压缩包的 SHA-256，再在临时目录中用 CMake 和 Ninja 生成两份数据库。

```sh
python tests/verify_cli.py --zlib-archive /path/to/zlib-1.3.1.tar.xz --clangd
```

脚本先取 `zlibstatic`、`example` 和 `minigzip` 三个目标，每种配置各有 17 个源文件。合并 Debug、Release 和重复的 Debug 后得到 34 条记录。然后再用全部目标逐条核对，确保静态库、共享库和不同示例的编译选项均保留。在 Linux GCC 和 Windows MinGW 的实测中，全量合并得到 68 条记录。具体数量取决于构建目标。

加上 `--clangd` 时，脚本还会在移动工作区前后分别解析 `adler32.c`。在 Windows 上使用 MinGW 时，可先在 PowerShell 中设置 `$env:CC = (Get-Command x86_64-w64-mingw32-gcc).Source`，方便 clangd 识别编译器的目标平台。未安装 clangd 时可省略该选项。

## 参考与许可

格式依据 [Clang JSON Compilation Database](https://clang.llvm.org/docs/JSONCompilationDatabase.html)。使用场景参考 [clangd 编译命令说明](https://clangd.llvm.org/design/compile-commands) 和 [CMake 导出选项](https://cmake.org/cmake/help/latest/variable/CMAKE_EXPORT_COMPILE_COMMANDS.html)。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
