# MoonCompDB · Clang 编译数据库合并与迁移

将 Debug 和 Release 构建目录下的 `compile_commands.json` 合并为一份供 clangd 使用的数据库，保留同一文件的不同编译配置。迁移工作区时，可先查看每条记录要改的字段和阻碍迁移的原因，再生成新的数据库。

## 运行示例

模块 `LING71671/compdb`。已用 MoonBit 1.0.0-rc1 验证 Wasm 与 Windows 原生后端。在项目根目录运行以下命令，输出重定向请使用新路径。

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

第一条检查一个确实存在的源文件。合并命令得到两条记录，分别含 `-g` 和 `-O3`。迁移命令同步调整工作目录、输入、输出和 `-I` 包含目录。 含空格的 CMake 示例里，第一次 `plan` 会把第 1 条记录列入 `review`。指定 Windows 引号规则后，第 1 条可以迁移，第 2 条不变。`normalize` 只将命令字符串转换为参数数组。

## 行为与边界

- 按 Clang 记录结构检查字段及编译器参数。`check --files` 额外检查工作目录和普通文件，按记录内的 `directory` 解析相对文件名。示例中的相对工作目录以运行时当前目录为准。
- 合并按首次出现的顺序保留记录。去重时先按顶层键排序，保留自定义字段和不同构建配置。`stats` 按拼出的源文件路径计数，未解析符号链接。
- `plan` 会列出变更、未变记录数和需人工复核的条目，编号从 1 开始。检查 `review` 即可知道还有哪些记录需要处理。`remap` 遇到任何阻塞项时不输出数据库，成功时将 JSON 写到标准输出。两个命令都不会执行编译命令或修改输入文件。
- `--syntax` 指的是生成数据库的机器所用的引号规则，可以选择 `windows` 或 `posix`。指定后会将 `command` 转为 `arguments`，若两者共存则先核对一致性。未指定时把命令当作不透明文本。遇到需要改写的命令请显式给出语法，复杂 shell 脚本应由构建系统直接导出参数数组。
- 前缀匹配区分大小写，有目录边界。支持盘符、绝对路径、`-I`、`-isystem`、`--sysroot=` 等常见选项。宏定义和相对参数按原值保留。可改写 `@` 后的响应文件路径，但不读其内容。无法确定如何处理的内嵌绝对路径会列入复核。

完整命令帮助可用 `moon run cmd/main -- --help` 查看。无效参数或输入返回非零退出码，错误写入标准错误流。

## 如何验证

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

用 CMake 与 Ninja 在含空格的临时目录生成 Debug 和 Release 两份真实编译数据库，核对合并、预检、命令解析及迁移。另用 `shlex.join` 和 `subprocess.list2cmdline` 对照 160 组参数。需要 Python 3.9+、CMake、Ninja 和 C 编译器。 验证脚本仅用于测试，日常使用无需 Python。原生环境可另跑 `moon test --target native --deny-warn`。

要对照 Windows 原生可执行文件，可再运行以下两条命令。其他系统使用本机生成的可执行文件路径。

```powershell
moon build --target native --release --deny-warn
python tests/verify_cli.py --binary ./_build/native/release/build/cmd/main/main.exe
```

## 参考与许可

格式依据 [Clang JSON Compilation Database](https://clang.llvm.org/docs/JSONCompilationDatabase.html)。使用场景参考 [clangd 编译命令说明](https://clangd.llvm.org/design/compile-commands) 和 [CMake 导出选项](https://cmake.org/cmake/help/latest/variable/CMAKE_EXPORT_COMPILE_COMMANDS.html)。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
