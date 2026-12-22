# lore.nvim 设计文档

## 背景与目标

`lore`（`/home/lihongyan/Apps/lore`，GitHub `lhongyan/lore`）是一个 Rust 编写的本地 AI 智能体会话索引与三栏 TUI 检索工具。`lore.nvim` 的目标是在 Neovim 内把 `lore` 作为对话框式检索入口使用：

1. 在 Neovim 浮窗（或当前窗口）中打开 `lore` TUI，支持带初始搜索关键词启动。
2. 在 `lore` 中选中某个会话（session）后，退出浮窗并在 Neovim 中以只读 Markdown buffer 查看完整对话。

## 范围与非目标

**包含（v1）**：
- 浮窗 / 当前窗口两种打开方式（默认浮窗），窗口大小、边框、标题、位置可配。
- 命令：`:Lore [关键词]`、`:LoreToggle [关键词]`、`:LoreShow [id或唯一前缀]`、`:LoreClose`。
- 在 TUI 中选中会话后回传 Neovim 并打开 `lore://<id>.md` 只读 Markdown buffer（调用 `lore export <id> --stdout` 生成内容）。
- 预览 buffer 内局部键位：`q` 关闭、`yc` 复制会话 ID、`yr` 复制恢复命令、`yC` 复制工作目录。
- Lua API：`setup`、`open`、`toggle`、`show`、`close`、`is_open`、`last_selected`、`on_exit`、`on_select` 回调。
- 测试：自带无第三方依赖的 Lua 测试脚本（无头 `nvim` 运行），覆盖单元逻辑与使用真实 `lore` 二进制的 PTY 端到端流程。

**不包含（YAGNI）**：
- 不在 Neovim 分屏中自动恢复会话（TUI 内用户仍可按 `r`/`R` 让 lore 自行恢复，或 `yr` 复制恢复命令）。
- 不做向当前 buffer 自动插入引用、不与 `agentic.nvim` 做深度内部 API 耦合（预览 buffer 是普通 Markdown，用户可自由复制或引用）。
- 不修改 `lore` 独立运行（不带参数直接跑 `lore`）的任何默认行为。

## 架构

沿用 `flowus.nvim` ↔ `flowus` 的结果文件回传模式：

```text
Neovim :Lore [query]
  └─ termopen(["lore", ...cfg.args, "--query", query?, "--result-file", tmp.json, "--pick-on-enter"])
       ├─ 目录项 Enter：仍进入目录（不变）
       ├─ session 项 Enter（--pick-on-enter）：原子写入 tmp.json { action="open", id, ... } 并退出 TUI
       └─ q / Esc 直接退出：不写结果文件，浮窗关闭，不弹预览
  └─ termopen on_exit 回调：
       ├─ 清理浮窗 / 恢复 prev_buf、删除临时 JSON
       ├─ 若有选中结果：缓存 last_selected，调用 on_select(result, code)
       └─ 若 result.action == "open" 且 open_on_enter：调用 lore export <id> --stdout → 打开只读 Markdown buffer
```

## lore CLI 新增参数（TUI 专用，非 global 避免与子命令参数冲突）

在 `Cli` 顶层定义（不加 `global = true`，只作用于无子命令的 TUI 分支）：
- `--query <TEXT>`：启动 TUI 时预填并立即执行搜索（`search_focused = false`、`search_backup = None`、`focus = List`，等同于 `/` 输入后已按 Enter 确认的状态）。此时在列表按 `Esc` 走原有“清空搜索返回目录”逻辑。
- `--result-file <PATH>`：TUI 退出时若有 pick 结果则写入 JSON（写 `<target>.tmp` 后 `fs::rename` 原子替换）。
- `--pick-on-enter`：开启后 `App::perform_enter` 中，对非目录项（session）不写剪贴板，改为保存 `picked_session = Some(meta)`、取消索引进程请求并设置 `should_quit = true`。目录项 `Enter` 仍进入目录；预览焦点下的 `Enter` 原有行为不受影响。

JSON 结构（`lore::tui::write_pick_result` 写入）：
`action`（`"open"`）、`id`、`title`、`cwd`、`source`、`session_dir`、`wire_path`、`state_path`、`updated_at`。

## lore.nvim 模块与职责

- `lua/lore/init.lua`：默认配置与深合并、`setup`、参数规范化（列表形式传给 `termopen`，避免中文关键词带空格的 shell 引号问题）、浮窗几何计算、`close`/`is_open`/`toggle`、`run_cli`（`vim.system` 封装 `export` 等子命令）、Markdown buffer 创建与复用（`nofile`、可 listing、记录 `lore_session_id` / `lore_cwd` / `lore_title` buffer 变量）、`on_exit` 调度。
- `plugin/lore.lua`：`vim.g.loaded_lore_nvim` 守卫与 4 个用户命令注册。
- `doc/lore.txt`：`:help lore` 文档。

## 错误处理

- `command` 不存在或 TUI 启动失败（`termopen` 返回 `<= 0`）：关闭窗口并 `vim.notify(..., ERROR)`。
- 选中 JSON 不存在、非合法 JSON 或缺 `id`：忽略并视为普通退出，不报错弹窗。
- `lore export` 非零退出：不创建/不覆盖预览 buffer，`vim.notify(stderr, ERROR)`；不阻断 `on_exit` / `on_select` 回调。
- 同一 session 重复预览：若 `lore://<id>.md` buffer 已存在则复用并刷新内容（避免缓冲区列表堆积多个同名只读页）。

## 测试方案

1. Rust 集成测试（`lore/tests/pick_on_enter.rs`）：
   - `--query` 对应的初始搜索方法使 `query` 生效且搜索结果就位；
   - 目录项 `Enter` 仍进入目录（`selected_folder` 时 `should_quit == false`）；
   - session 项在 `pick_on_enter = true` 时 `Enter` 设置 `should_quit`、`picked_session` 且不写剪贴板状态文案；
   - `q` 退出时 `picked_session` 为空（不会生成带 `action` 的文件）；
   - `write_pick_result` 原子写入且 JSON 字段完整。
2. `lore.nvim` 测试（`tests/run.lua` + 假 CLI + 真二进制）：
   - 假 `lore` 脚本：验证 `--query` 带空格透传正确、普通退出不弹 buffer、选中退出弹出只读 Markdown（`ft=markdown`、`modifiable=false`、含导出正文、局部键位生效）、`export` 失败时通知错误且不弹 buffer、`toggle`/`close` 幂等。
   - 真 `lore` 二进制 + 临时 `--sessions-dir` / `--cache-dir`：在 `termopen` PTY 里运行真实 TUI，等待索引与搜索完成后 `chansend(job, "\r")` 模拟 Enter，断言 Neovim 端收到 JSON 并自动打开包含正确会话 ID 与对话内容的 `lore://...md` buffer。
