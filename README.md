# MoonCompDB · Clang 编译数据库合并与迁移

把 Debug 与 Release 等构建目录中的 `compile_commands.json` 整理成一份供 clangd 使用的数据库。同一源文件的不同编译参数会分别保留。迁移工作区时，可以显式指定旧目录和新目录。

## 运行示例

模块 `LING71671/compdb`。已用 MoonBit 1.0.0-rc1 验证 Wasm 与 Windows 原生后端。在项目根目录运行以下命令。

```sh
moon run cmd/main -- check examples/local.json --files
moon run cmd/main -- merge examples/debug.json examples/release.json examples/debug.json
moon run cmd/main -- remap examples/debug.json /work /newroot
moon run cmd/main -- stats examples/debug.json
```

第一条检查一个确实存在的源文件。合并命令得到两条记录，分别含 `-g` 和 `-O3`。迁移命令同步调整工作目录、输入、输出和 `-I` 包含目录。

## 行为与边界

- 按 Clang 记录结构检查字段及编译器参数。`check --files` 额外检查工作目录和普通文件，按记录内的 `directory` 解析相对文件名。示例中的相对工作目录以运行时当前目录为准。
- 合并按首次出现的顺序保留记录。去重时先按顶层键排序，保留自定义字段和不同构建配置。`stats` 按拼出的源文件路径计数，未解析符号链接。
- 迁移按目录边界、区分大小写，支持盘符路径、分离的绝对路径、`-I`、`-isystem`、`--sysroot=` 等常用选项。`-D` 宏和相对参数保留原文。工具不会执行编译命令，遇到包含旧前缀的 shell 字符串会终止并提示重新导出 `arguments`。

完整命令帮助可用 `moon run cmd/main -- --help` 查看。无效参数或输入返回非零退出码，错误写入标准错误流。

## 如何验证

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

验证脚本在含空格的临时目录内生成 Debug 和 Release 两份 CMake 数据库，核对合并、变体、路径缺失和错误类型。需要 Python 3、CMake、Ninja 与一个可用的 C 编译器。 验证脚本仅用于测试，日常使用无需 Python。原生环境可另跑 `moon test --target native --deny-warn`。

## 参考与许可

格式依据 [Clang JSON Compilation Database](https://clang.llvm.org/docs/JSONCompilationDatabase.html)。使用场景参考 [clangd 编译命令说明](https://clangd.llvm.org/design/compile-commands) 和 [CMake 导出选项](https://cmake.org/cmake/help/latest/variable/CMAKE_EXPORT_COMPILE_COMMANDS.html)。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
