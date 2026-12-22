# MoonCompDB 版本记录

## 0.2.0

### 新功能

- `plan` 和 `remap` 可重复指定 `--map OLD_DIR NEW_DIR` 或复用 `--map-file FILE`。一次迁移多棵目录树时，最长的目录前缀优先，规则不会串联生效。
- `--rebase-relative` 能在源码与构建目录分别迁移时修正失效的相对路径。预检支持 `--fail-on-review`。
- `merge --report` 将每条输出记录追溯到具体输入和原始记录号。`--syntax` 可在去重前统一命令表示，`--resolve-directories` 可在合并前固定各自的工作目录。
- `check --includes` 检查显式头文件搜索目录。`check --syntax` 可以发现非法命令和不一致的双重表示。
- `--clangd` 可导出仅含标准字段且工作目录为绝对路径的副本。`check --clangd` 会报告兼容性问题。默认仍保留扩展字段。
- 支持从 `-` 读取一份输入。用 `-o FILE` 或 `--output FILE` 创建数据库时拒绝覆盖现有文件。`--version` 显示已安装的版本。
- MoonBit 库增加 `plan_many`、`remap_many`、`parse_mappings`、`resolve_directory`、`checked_source_path`、`include_directories`、`merge_report`、`extension_keys` 和 `clangd_entry`。用法见[可执行示例](guide.mbt.md)。

### 从 0.1.0 升级

- 原有单目录迁移接口仍可用。`check --files` 现在会相对于数据库文件所在目录解释相对的 `directory`。通过标准输入传入时仍以当前目录为准。
- 在 MSVC 的 `/link` 后按链接器选项处理路径，保留 `/INCREMENTAL` 等开关。文件检查和相对路径迁移会报告无法定位的盘符相对路径，例如 `D:folder`。
- 数据库和映射文件可带一个开头的 UTF-8 BOM。重复 JSON 键仍会被拒绝。
- 参数用法错误统一返回 2，数据或文件错误返回 1。脚本需要在发现复核项时退出，可加 `plan --fail-on-review`。普通预检的退出码保持不变。
- 如需读取名为 `-` 的文件，请使用 `./-`。文件名以短横线开头时可写成相对路径，或把它放在 `--` 后。

## 0.1.0

首个公开版本，支持结构检查、文件检查、完整记录去重、统计、命令拆分、单目录迁移和逐参数预览。
