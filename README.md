# MoonCompDB · Clang 编译数据库合并与迁移

MoonCompDB 是用 MoonBit 编写的命令行工具和库。它合并不同构建目录的 `compile_commands.json`，保留同一源文件的不同编译配置，检查源文件与头文件搜索目录，并在迁移工作区前列出要修改的路径和需要复核的记录。

**0.2.0** 支持在一次操作中分别迁移源码、构建目录和 SDK。可以用 `merge --report` 查找每条记录的来源，用 `--clangd` 单独导出仅含标准字段的副本。详见[版本记录](https://github.com/LING71671/compdb/blob/main/CHANGELOG.md)。

## 安装

用 MoonBit 工具链从 [Mooncakes](https://mooncakes.io/docs/LING71671/compdb) 安装命令行程序。

```sh
moon install LING71671/compdb/cmd/mooncompdb@0.2.0
mooncompdb --version
mooncompdb --help
```

要在自己的 MoonBit 模块中调用库，请运行 `moon add LING71671/compdb`，再将 `"LING71671/compdb"` 加入目标包的 `moon.pkg` 导入列表。[MoonBit 使用指南](https://github.com/LING71671/compdb/blob/main/guide.mbt.md)包含随 `moon test` 执行的示例。

## 从两份 CMake 数据库生成 clangd 副本

假设项目下已有 `build/Debug` 和 `build/Release` 两个目录，均由 CMake 导出数据库。先检查合并结果，再写入一个新文件。

```sh
mooncompdb merge build/Debug/compile_commands.json build/Release/compile_commands.json --clangd --report
mooncompdb merge build/Debug/compile_commands.json build/Release/compile_commands.json --clangd -o compile_commands.json
mooncompdb check compile_commands.json --files --clangd --json
```

- 默认合并比较完整记录，保留自定义字段。加上 `--clangd` 后，工具先解析相对工作目录并去除扩展字段，再比较记录。仅扩展字段不同的记录此时会合为一条。原始输入不会被修改。
- `--report` 只输出合并报告。`summary` 给出记录数、重复数和具有多种配置的文件。`entries` 按输出顺序列出每条记录的 `origins`，其中 `input` 指向 `inputs` 中的第几份数据库，`entry` 指向其中的第几条记录。编号均从 1 开始。报告不含完整命令、宏值或扩展字段的值。
- 同一条记录既有 `command` 又有 `arguments` 时，导出 clangd 副本前需用 `--syntax posix` 或 `--syntax windows` 核对两者。指定此选项也能让合并时的命令字符串与等价参数数组去重。
- 只想固定每份数据库中相对工作目录的含义时，使用 `merge --resolve-directories` 或 `normalize --resolve-directories`，扩展字段仍会保留。建议合并不同目录下使用 `"directory": "."` 的数据库时启用。

### 文件和管道

`merge`、`normalize` 和 `remap` 默认将数据库写到标准输出。`-o FILE` 或 `--output FILE` 会先在同一目录写临时文件，成功后才改名为目标文件。目标已存在时拒绝覆盖，包括输入文件本身。请预先创建父目录。不要用 shell 的 `>` 重定向到输入文件。

任一数据库输入或映射文件可写为 `-`，表示标准输入。每次调用只允许读一次标准输入，相对工作目录以当前目录为基准。以下示例可以直接在仓库根目录执行。

```sh
mooncompdb merge examples/debug.json examples/release.json | mooncompdb stats -
```

## 从源码运行示例

已用 MoonBit 1.0.0-rc1 在 Windows 和 Linux 上验证 Wasm 与原生后端。未安装命令行程序时，在项目根目录运行以下命令。

```sh
moon run cmd/main -- check examples/local.json --files
moon run cmd/main -- merge examples/debug.json examples/release.json examples/debug.json
moon run cmd/main -- merge examples/debug.json examples/release.json examples/debug.json --report
moon run cmd/main -- remap examples/debug.json /work /newroot
moon run cmd/main -- stats examples/debug.json
moon run cmd/main -- plan examples/cmake-windows.json 'C:/Work Area' 'D:/workspace'
moon run cmd/main -- plan examples/cmake-windows.json 'C:/Work Area' 'D:/workspace' --syntax windows
moon run cmd/main -- remap examples/cmake-windows.json 'C:/Work Area' 'D:/workspace' --syntax windows
moon run cmd/main -- normalize examples/cmake-windows.json --syntax windows
```

第一条检查一个确实存在的源文件。合并命令得到两条记录，分别含 `-g` 和 `-O3`。迁移命令同步调整工作目录、输入、输出和 `-I` 包含目录。`normalize` 只将命令字符串转换为参数数组。

已经安装命令行程序时，可以把示例中的 `moon run cmd/main --` 换成 `mooncompdb`。两个入口共用同一套实现。合并报告显示第 1 份和第 3 份输入的 `hello.c` 落在同一条 Debug 记录上。

## 分开迁移源码和构建目录

`examples/split-build.json` 中的编译器在 `C:/Work Area/build/Debug` 工作，源文件为 `../../src/hello.c`。用 `examples/roots.json` 保存两条映射，方便预检和迁移复用同一份配置。

```json
[
  {"from": "C:/Work Area", "to": "D:/workspace"},
  {"from": "C:/Work Area/build", "to": "E:/cache"}
]
```

```sh
mooncompdb plan examples/split-build.json --map-file examples/roots.json --rebase-relative --clangd --details --fail-on-review
mooncompdb remap examples/split-build.json --map-file examples/roots.json --rebase-relative --clangd -o relocated.json
```

| 检查项 | 迁移结果 |
| --- | --- |
| 工作目录 | `E:/cache/Debug`，更长的目录前缀优先 |
| 源文件和第 8 个参数 | `D:/workspace/src/hello.c` |
| 第 2 个参数 | `-ID:/workspace/src/include` |
| 生成的头文件目录和输出 | `generated` 和 `obj/hello.obj` 仍相对新工作目录有效 |
| 第三方目录 | `C:/third-party/include` 保持原值 |
| 扩展字段 | `--clangd` 会移除 `metadata`，省略此选项即可保留 |

也可以直接重复使用 `--map OLD_DIR NEW_DIR`。每条原始路径只匹配一次，目标不会被另一条规则继续替换。单目录仍可直接使用 `OLD_DIR NEW_DIR`。映射文件与命令行目录对不能混用。来源重复、空映射和未知配置字段都会报错。

`--rebase-relative` 按原工作目录计算相对路径指向的目标，再检查它在新工作目录下是否仍然有效。只有会指错位置的路径才会改写为绝对路径。计算只依据路径分量，不访问符号链接或读取响应文件内容。未启用时相对路径保持原样。对含 `command` 的记录使用此功能时必须指定 `--syntax`。

## 排查 clangd 索引失败

只检查结构可以用 `check FILE`。可按需要组合以下选项。

| 选项 | 额外检查 |
| --- | --- |
| `--files` | 工作目录和源文件是否存在、类型是否正确 |
| `--includes` | `-I`、`-isystem`、`-iquote`、`-idirafter`、`-F`、`-iframework`、`-imsvc`、`/I`、`/external:I` 显式指定的搜索目录 |
| `--syntax windows` 或 `--syntax posix` | 命令能否拆分，拆分结果与已有参数数组是否一致 |
| `--clangd` | 是否含有扩展字段、相对工作目录或未经核对的双重命令表示 |
| `--json` | 将完整报告写入标准输出，包含失败的记录 |

使用 `--includes` 检查命令字符串时需指定 `--syntax`。该检查只关注显式搜索目录，不读取响应文件，不推断编译器默认搜索目录，也不尝试解析待编译源码中的 `#include`。使用 sysroot 占位符的路径需要手动确认。所有检查均不会启动编译器或 clangd。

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

Windows 的 [`D:folder` 这类路径](https://learn.microsoft.com/zh-cn/dotnet/standard/io/file-path-formats) 依赖 D 盘各自的当前目录。数据库没有保存这个状态。检查工作目录、源文件或头文件目录时，工具会分别报告 `invalid_directory`、`invalid_file` 或 `invalid_include`，并继续检查后面的记录。请先在构建机上确认实际路径，再填入完整的盘符和目录。

同一示例加上 `--includes` 会多出第 1 条记录的 `missing_include`。报告里的 `flag` 为 `-I`，`argument` 为 4，指向真正包含路径的参数。路径存在但不是目录时报告 `include_not_directory`。命令、搜索选项和 clangd 兼容性问题分别使用 `syntax_required`、`invalid_command`、`invalid_include`、`extra_fields` 和 `clangd_incompatible`。

## 如何读迁移预检报告

以 `examples/cmake-windows.json` 为例。第一次运行 `plan` 时，第 1 条记录的 `command` 含旧路径，工具需要知道如何拆分带空格的参数。默认情况下 `plan` 成功返回报告，`review` 中仍有一项。在 CI 中可加 `--fail-on-review`，让有复核项的预检在写出报告后以状态码 1 结束。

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

遇到 MSVC 的 [`/link` 分隔符](https://learn.microsoft.com/en-us/cpp/build/reference/link-pass-options-to-linker) 后，工具只识别链接器的 `/LIBPATH:`、`/IMPLIB:`、`/OUT:`、`/PDB:`、响应文件和独立路径。`check --includes` 会跳过这部分参数，避免把 `/INCREMENTAL` 误读为 `/I` 搜索目录。

## 行为与边界

- 按 Clang 记录结构检查字段及编译器参数。`check --files` 额外检查工作目录和普通文件。按 [Clang 的路径规则](https://clang.llvm.org/docs/JSONCompilationDatabase.html#format)，相对的 `directory` 以数据库文件所在目录为准，相对的 `file` 再从该工作目录查找。通过符号链接打开数据库时使用链接所在目录。
- 合并按首次出现的顺序保留记录。比较时忽略各层 JSON 对象的键顺序，包括自定义字段中的嵌套对象。数组顺序、编译参数、输出文件和扩展字段的值都参与比较。`stats` 按拼出的源文件路径计数，未解析符号链接。
- `plan` 会列出变更、未变记录数和需人工复核的条目，编号从 1 开始。检查 `review` 即可知道还有哪些记录需要处理。`remap` 遇到任何阻塞项时不输出数据库，成功时将 JSON 写到标准输出。两个命令都不会执行编译命令或修改输入文件。
- `--syntax` 指的是生成数据库的机器所用的引号规则，可以选择 `windows` 或 `posix`。指定后会将 `command` 转为 `arguments`，若两者共存则先核对一致性。未指定时把命令当作不透明文本。遇到需要改写的命令请显式给出语法，复杂 shell 脚本应由构建系统直接导出参数数组。
- 新旧前缀都应是根目录以下的绝对路径，不能包含 `.` 或 `..` 路径分量。前缀匹配区分大小写，有目录边界。支持盘符、绝对路径、`-I`、`-isystem`、`--sysroot=` 等常见选项。可改写 `@` 后的响应文件路径，但不读其内容。无法确定如何处理的内嵌绝对路径会列入复核。
- 分开写的宏定义（如 `-D ROOT=/work/data`）也保留原值。复核原因中 `argument 3` 表示参数数组的第三项，编译器名称算第一项。

完整帮助可用 `moon run cmd/main -- --help` 查看。成功返回 0。数据、文件、检查或迁移失败返回 1。命令行用法错误返回 2。错误消息写入标准错误流，`check --json` 和 `plan --fail-on-review` 在发现问题时仍会把报告写到标准输出。

## 如何验证

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

验证脚本需要 Python 3.9+、CMake、Ninja 和 C 编译器。它在含空格的目录中生成 Debug 和 Release 两份真实编译数据库，核对合并、预检、包含目录和前缀映射，移除原始源文件后再次检查迁移结果。日常使用无需 Python。

脚本还会对照 1,452 组路径用例，检查 `plan` 报告与 `remap` 输出是否都符合预期。用例包括中文目录、盘符、相似前缀和相对路径。命令拆分另用 `shlex.join` 和 `subprocess.list2cmdline` 验证 160 组参数。

如果已安装 clangd，可运行 `python tests/verify_cli.py --clangd`，也可以在 `--clangd` 后给出可执行文件路径。验证脚本会实际启动 clangd，先确认源码、构建产物和第三方头文件分开存放时都能找到，再读取 CMake 迁移后的数据库并解析 `app.c`。此时 `app.h` 只存在于迁移后的包含目录。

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
