# lore.nvim

在 Neovim 中拉起 [lore](https://github.com/lhongyan/lore) 本地智能体会话检索 TUI，选中会话后直接回到 Neovim 以只读 Markdown 查看完整对话。交互参考 `flowus.nvim` / `yazi.nvim` 的结果回传思路。

解决的问题：在 Neovim 里写代码时想起“这个问题以前让 AI 处理过”，不用切出编辑器去找工作目录和 session ID——浮窗里搜一下，回车就在 Markdown 窗口看当时的完整讨论。

## 特性

- 在 Neovim 浮动窗口（默认占屏 92%）中运行 `lore` TUI，退出自动清理窗口和临时结果文件；也支持当前窗口打开。
- `:Lore 关键词` 直接带初始搜索词进入 `lore` 搜索结果态（支持中文和空格）。
- 在 `lore` 中对 session 按 `Enter`：退出浮窗，在当前窗口（或分屏）打开 `lore://<id>.md` 只读 Markdown 完整对话（底层调用 `lore export <id> --stdout`）。
  - 目录项上的 `Enter` 仍然只是进入子目录，不会退出。
  - 直接按 `q` / `Esc` 退出 TUI 时不弹出预览。
- 预览 buffer 内局部键位：`q` 关闭、`yc` 复制会话 ID、`yC` 复制工作目录、`yr` 复制恢复会话命令（自动调用 `lore resume --print-command`，与 lore 自身检测到的恢复命令一致）。
- 提供 `on_select` / `on_exit` 回调和 `last_selected()`，方便自定义后续动作（例如发送给你使用的 AI 对话框插件）。
- 零外部 Lua 依赖，纯 Lua 实现，使用 `termopen`（传 argv 列表，无 shell 拼接转义问题）和 `vim.system`。

## 依赖

- Neovim 0.10+（使用 `vim.system`、`vim.json`）
- 支持 `--query`、`--result-file`、`--pick-on-enter` 的 `lore` CLI（本仓库旁边的 `lore` Rust 项目构建，`cargo build --release`）

## 安装（lazy.nvim）

GitHub 安装（与 flowus.nvim 相同的日常用法）：

```lua
{
  "lhongyan/lore.nvim",
  cmd = { "Lore", "LoreToggle", "LoreShow", "LoreClose" },
  keys = {
    { "<leader>fl", "<cmd>Lore<cr>", desc = "lore 会话检索" },
  },
  opts = {
    command = "lore",
  },
}
```

本地开发目录加载（改本地源码即时生效）：

```lua
{
  dir = "/home/lihongyan/Apps/lore.nvim",
  name = "lore.nvim",
  cmd = { "Lore", "LoreToggle", "LoreShow", "LoreClose" },
  keys = {
    { "<leader>fl", "<cmd>Lore<cr>", desc = "lore 会话检索" },
  },
  opts = {
    command = "lore",
  },
}
```

若不调用 `setup()`，插件也会用默认配置工作，可执行 `:Lore`。

## 命令

| 命令 | 说明 |
|---|---|
| `:Lore [关键词]` | 打开浮窗 TUI，可带初始搜索词 |
| `:Lore! [参数]` | 打开 TUI，把参数原样透传给 lore CLI（如 `:Lore! --theme gruvbox-light`） |
| `:LoreToggle [关键词]` | 打开或关闭 TUI 浮窗（支持 `!` 透传参数） |
| `:LoreShow [id或前缀]` | 不打开 TUI，直接预览指定会话的 Markdown；省略时用上次选中的会话 |
| `:LoreClose` | 关闭 lore 窗口 |

TUI 浮窗内：
- `lore` 原生键位全部可用：`/` 输入搜索（回车确认保留结果，再回车选中 session）、`hjkl`/方向键移动、`Tab` 聚焦预览栏、`z` 在 TUI 内看全屏对话、`r` 在 TUI 内恢复会话等。
- 因为传了 `--pick-on-enter`，**在 session 上按 `Enter` 会选中并退出浮窗**，回到 Neovim 打开 Markdown 预览；想复制恢复命令而不离开浮窗可改用 `lore` 内的 `y`/`C` 键或 `cc` 等前缀复制键。
- 浮窗外强制关闭键：终端模式 `Ctrl+q`，终端普通模式 `q` / `Esc`（这些只关浮窗，不回传选中项）。

## 配置

```lua
require("lore").setup({
  command = "lore",
  args = {}, -- 例如 { "--config", "/path/to/config.json" }，所有调用都会带上
  floater = {
    enabled = true,
    border = "rounded",
    width = 0.92,
    height = 0.92,
    x = 0.5,
    y = 0.5,
    title = " lore ",
    title_pos = "center",
  },
  preview = {
    placement = "current", -- "current" | "split" | "vsplit"
  },
  keymaps = {
    open = false,          -- 默认不绑定全局键位
    close = "<C-q>",
    close_preview = "q",
    copy_id = "yc",
    copy_resume = "yr",
    copy_cwd = "yC",
  },
  pick_on_enter = true,
  open_on_enter = true,    -- 设为 false 时只回传 last_selected，不自动弹 Markdown
  on_select = function(session, code)
    -- session = { action = "open", id, title, cwd, source, session_dir, wire_path, state_path, updated_at }
  end,
  on_exit = function(code) end,
})
```

## Lua API

```lua
local lore = require("lore")

lore.setup(opts)
lore.open(query, opts)       -- opts: extra_args / open_on_enter / placement / on_select
lore.toggle(query, opts)
lore.show(ref, opts)         -- ref 支持完整 ID 或唯一前缀；省略则用 last_selected()
lore.close()
lore.is_open()
lore.last_selected()
```

## 测试

```bash
make test
# 或指定 nvim 与 lore 二进制：
NVIM=/path/to/nvim LORE_TEST_BIN=/path/to/lore make test
```

测试包含两部分：
1. 使用临时假 `lore` 脚本验证参数透传、退出回传、Markdown 只读预览、键位复制、错误分支、toggle/非浮窗恢复 buffer。
2. 使用真实 `lore` 二进制 + 临时会话目录（不碰你的真实会话和默认缓存库）在 PTY 中端到端运行：TUI 带关键词启动 → 发送回车 → 读取结果 JSON → 生成 `lore://...md` 预览。

## 目录结构

```text
lore.nvim/
├── lua/lore/init.lua
├── plugin/lore.lua
├── doc/lore.txt
├── tests/run.lua
├── docs/superpowers/specs/
└── Makefile
```
