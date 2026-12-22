local source = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(source, ":p"):gsub("/tests/run%.lua$", "")

vim.opt.runtimepath:prepend(root)
vim.o.swapfile = false
vim.o.columns = 180
vim.o.lines = 50
dofile(root .. "/plugin/lore.lua")

local lore = require("lore")
local tmp_root = vim.fn.tempname()
vim.fn.mkdir(tmp_root, "p")

local failures = {}
local passed = 0

local function log_line(s)
  io.stdout:write(s .. "\n")
  io.stdout:flush()
end

local function run_test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then
    passed = passed + 1
    log_line("[PASS] " .. name)
  else
    table.insert(failures, name .. "\n" .. tostring(err))
    log_line("[FAIL] " .. name .. "\n" .. tostring(err))
  end
  pcall(lore.close)
end

local function assert_true(cond, msg)
  if not cond then
    error(msg or "assertion failed", 2)
  end
end

local function assert_eq(a, b, msg)
  if a ~= b then
    error(string.format("%s\nexpected: %s\nactual:   %s", msg or "not equal", vim.inspect(b), vim.inspect(a)), 2)
  end
end

local function feed(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
end

local fake_bin = tmp_root .. "/fake-lore.sh"
local fake_log = tmp_root .. "/fake-lore.log"
local fake_script = string.format([[
#!/usr/bin/env bash
{
  echo "---"
  printf '%%s\n' "$@"
} >> "%s"
mode="${FAKE_LORE_MODE:-pick}"
if [ "${1:-}" = "export" ]; then
  if [ "${2:-}" = "bad_id" ]; then
    echo "模拟会话不存在" >&2
    exit 3
  fi
  cat <<'EOF'
# 模拟会话标题

- 会话 ID: `session_fake_123`
- 来源: `kimi`
- 工作目录: `/work/fake`

## 对话

### 用户 · 2026-01-01

显卡闪退怎么排查？
EOF
  exit 0
fi
if [ "${1:-}" = "resume" ]; then
  printf "cd '/work/fake' && kimi --session 'session_fake_123'\n"
  exit 0
fi
if [ "$mode" = "sleep" ]; then
  sleep 30
  exit 0
fi
rf=""
while [ $# -gt 0 ]; do
  if [ "$1" = "--result-file" ]; then rf="$2"; shift 2; else shift; fi
done
if [ "$mode" = "pick" ] && [ -n "$rf" ]; then
  cat > "$rf" <<'EOF'
{"action":"open","id":"session_fake_123","title":"模拟会话标题","cwd":"/work/fake","source":"kimi"}
EOF
fi
exit 0
]], fake_log)
local f = assert(io.open(fake_bin, "wb"))
f:write(fake_script)
f:close()
vim.fn.setfperm(fake_bin, "rwxr-xr-x")

local function reset_fake_env(mode)
  vim.fn.writefile({}, fake_log)
  vim.env.FAKE_LORE_MODE = mode
  require("lore").setup({
    command = fake_bin,
    args = {},
    keymaps = { open = false },
    floater = { enabled = true },
    preview = { placement = "current" },
  })
end

local function read_blocks()
  local blocks, cur = {}, nil
  for _, line in ipairs(vim.fn.readfile(fake_log)) do
    if line == "---" then
      cur = {}
      table.insert(blocks, cur)
    elseif cur then
      table.insert(cur, line)
    end
  end
  return blocks
end

local function list_lore_buffers()
  local out = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):match("^lore://") then
      table.insert(out, b)
    end
  end
  return out
end

local function find_named_buf(suffix)
  for _, b in ipairs(list_lore_buffers()) do
    if vim.api.nvim_buf_get_name(b):sub(-#suffix) == suffix then
      return b
    end
  end
  return nil
end

-- 1. Query passthrough as single argv + plain quit does not open preview
run_test("plain quit with Chinese space query does not open preview", function()
  reset_fake_env("quit")
  vim.cmd("edit " .. vim.fn.tempname())
  local origin_buf = vim.api.nvim_get_current_buf()
  vim.cmd("Lore 显卡 闪退")
  assert_true(lore.is_open(), "lore window should be open right after command")
  local closed = vim.wait(5000, function() return not lore.is_open() end, 20)
  assert_true(closed, "lore window did not close")
  vim.wait(200)
  assert_eq(vim.api.nvim_get_current_buf(), origin_buf, "origin buffer should be preserved")
  local blocks = read_blocks()
  assert_eq(#blocks, 1, "fake lore should be invoked once")
  local args = blocks[1]
  local joined = table.concat(args, "|")
  assert_true(joined:find("--query|显卡 闪退", 1, true) ~= nil, "query not passed as single arg: " .. joined)
  assert_true(joined:find("--result-file", 1, true) ~= nil, "--result-file missing")
  assert_true(joined:find("--pick-on-enter", 1, true) ~= nil, "--pick-on-enter missing")
  assert_eq(lore.last_selected(), nil, "last_selected must remain nil on plain quit")
  assert_eq(#list_lore_buffers(), 0, "no preview buffer should be created on plain quit")
end)

-- 2. Pick returns JSON, opens read-only markdown with working maps and reuses buffer
run_test("pick session opens read-only Markdown preview with local maps", function()
  reset_fake_env("pick")
  local selected_via_cb = nil
  require("lore").setup({
    command = fake_bin,
    on_select = function(sel)
      selected_via_cb = sel
    end,
  })
  vim.cmd("Lore 显卡")
  local ok = vim.wait(8000, function()
    local b = find_named_buf("session_fake_123.md")
    return b ~= nil and vim.api.nvim_buf_is_loaded(b) and not vim.bo[b].modifiable and vim.bo[b].filetype == "markdown"
  end, 30)
  assert_true(ok, "preview buffer did not open after pick")
  local buf = find_named_buf("session_fake_123.md")
  vim.api.nvim_set_current_buf(buf)
  assert_eq(lore.is_open(), false, "TUI window should be closed")
  assert_eq(vim.bo[buf].filetype, "markdown")
  assert_eq(vim.bo[buf].modifiable, false)
  assert_true(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("显卡闪退怎么排查？", 1, true) ~= nil)
  assert_true(type(lore.last_selected()) == "table" and lore.last_selected().id == "session_fake_123")
  assert_true(type(selected_via_cb) == "table" and selected_via_cb.cwd == "/work/fake", "on_select callback not called")

  feed("yc")
  assert_eq(vim.fn.getreg('"'), "session_fake_123", "yc should yank session id")
  feed("yC")
  assert_eq(vim.fn.getreg('"'), "/work/fake", "yC should yank cwd")
  feed("yr")
  assert_true(vim.fn.getreg('"'):find("kimi --session 'session_fake_123'", 1, true) ~= nil, "yr should yank resume command")

  -- Re-show reuses same buffer
  local again = lore.show("session_fake_123")
  assert_eq(again, buf, "show should reuse existing buffer for same session id")
  assert_eq(#list_lore_buffers(), 1, "should still have only one lore preview buffer")

  -- q closes preview buffer
  feed("q")
  assert_true(not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf), "q should close preview buffer")
end)

-- 3. :LoreShow omitted arg uses last_selected; export failure notifies and creates no buffer
run_test("LoreShow uses last_selected and handles export errors", function()
  reset_fake_env("pick")
  local done_cb = false
  lore.open(nil, {
    open_on_enter = false,
    on_select = function()
      vim.defer_fn(function() done_cb = true end, 100)
    end,
  })
  local ok_wait = vim.wait(5000, function() return done_cb end, 20)
  assert_true(ok_wait, "on_select callback should fire")
  local names = {}
  for _, lb in ipairs(list_lore_buffers()) do
    table.insert(names, vim.api.nvim_buf_get_name(lb) .. "(loaded=" .. tostring(vim.api.nvim_buf_is_loaded(lb)) .. ")")
  end
  assert_eq(#list_lore_buffers(), 0, "open_on_enter=false must not auto-open buffer: " .. table.concat(names, ", "))

  vim.cmd("LoreShow")
  assert_true(find_named_buf("session_fake_123.md") ~= nil, ":LoreShow without arg should show last_selected")

  local errors = {}
  local orig_notify = vim.notify
  vim.notify = function(msg, lvl)
    if lvl == vim.log.levels.ERROR then
      table.insert(errors, tostring(msg))
    end
  end
  local res = lore.show("bad_id")
  vim.notify = orig_notify
  assert_eq(res, nil)
  assert_eq(#errors, 1, "export error should notify once")
  assert_true(find_named_buf("bad_id.md") == nil)
end)

-- 4. Toggle and non-floating mode cleanup
run_test("toggle and non-floating open/close restore state", function()
  reset_fake_env("sleep")
  lore.setup({ floater = { enabled = false } })
  vim.cmd("enew")
  local prev_buf = vim.api.nvim_get_current_buf()
  lore.toggle()
  assert_true(lore.is_open(), "toggle should open in non-floating mode")
  lore.toggle()
  assert_eq(lore.is_open(), false, "second toggle should close")
  assert_eq(vim.api.nvim_get_current_buf(), prev_buf, "non-floating close should restore previous buffer")

  lore.setup({ floater = { enabled = true } })
  vim.cmd("LoreToggle")
  assert_true(lore.is_open())
  vim.cmd("LoreClose")
  assert_eq(lore.is_open(), false)
end)

-- 5. Real lore binary end-to-end in a real PTY
run_test("real lore binary: TUI query -> Enter -> result JSON -> Markdown preview", function()
  local real_bin = os.getenv("LORE_TEST_BIN") or "/home/lihongyan/Apps/lore/target/release/lore"
  assert_eq(vim.fn.executable(real_bin), 1, "real lore binary not found: " .. real_bin)

  local tmp = vim.fn.tempname()
  local root = tmp .. "/sessions"
  local cache = tmp .. "/cache"
  local sd = root .. "/wd_e2e/session_e2e_lore_nvim"
  vim.fn.mkdir(sd .. "/agents/main", "p")
  vim.fn.mkdir(cache, "p")
  local keyword = "E2EXyzQ9显卡闪退"
  vim.fn.writefile({ vim.fn.json_encode({
    id = "session_e2e_lore_nvim",
    cwd = "/work/e2e-alpha",
    title = "E2EXyzQ9显卡闪退专属标题",
    createdAt = 1770000000000,
    updatedAt = 1770000001000,
  }) }, sd .. "/state.json")
  vim.fn.writefile({
    vim.fn.json_encode({ type = "turn.prompt", input = { { type = "text", text = keyword .. " 完整上下文正文" } } }),
  }, sd .. "/agents/main/wire.jsonl")

  local cfg_file = tmp .. "/config.json"
  vim.fn.writefile({ vim.fn.json_encode({
    log_dir = tmp .. "/logs",
    export_dir = tmp .. "/exports",
    watch_auto_sync = false,
    auto_index_on_start = false,
  }) }, cfg_file)

  local common_args = { "--config", cfg_file, "--sessions-dir", root, "--cache-dir", cache }
  local idx_argv = { real_bin }
  vim.list_extend(idx_argv, common_args)
  table.insert(idx_argv, "index")
  local idx = vim.system(idx_argv, { text = true }):wait(30000)
  assert_eq(idx.code, 0, "pre-index failed: " .. tostring(idx.stderr))

  lore.setup({
    command = real_bin,
    args = common_args,
    floater = { enabled = true },
    keymaps = { open = false },
    preview = { placement = "current" },
  })

  vim.cmd("edit " .. tmp .. "/placeholder.txt")
  lore.open(keyword)
  assert_true(lore.is_open(), "real TUI should be running in float terminal")

  local tui_buf = vim.api.nvim_get_current_buf()
  local ready = vim.wait(15000, function()
    if not vim.api.nvim_buf_is_valid(tui_buf) then
      return false
    end
    local text = table.concat(vim.api.nvim_buf_get_lines(tui_buf, 0, -1, false), "\n")
    return text:find(keyword, 1, true) ~= nil and text:find("e2e%-alpha") ~= nil
  end, 100)
  if not ready then
    local dump = vim.api.nvim_buf_is_valid(tui_buf) and table.concat(vim.api.nvim_buf_get_lines(tui_buf, 0, -1, false), "\n") or "(buf gone)"
    error("real TUI did not render expected session result; screen:\n" .. dump)
  end
  vim.wait(500)

  local chan = vim.bo[tui_buf].channel
  assert_true(chan and chan > 0, "terminal channel missing")
  vim.fn.chansend(chan, "\r")

  local ok = vim.wait(15000, function()
    local b = find_named_buf("session_e2e_lore_nvim.md")
    return not lore.is_open() and b ~= nil and vim.bo[b].filetype == "markdown"
  end, 50)
  if not ok then
    local ttext = vim.api.nvim_buf_is_valid(tui_buf) and table.concat(vim.api.nvim_buf_get_lines(tui_buf, 0, -1, false), "\n") or ""
    error("real TUI pick did not produce Markdown buffer. last_selected=" .. vim.inspect(lore.last_selected()) .. "\nscreen:\n" .. ttext)
  end

  local b = find_named_buf("session_e2e_lore_nvim.md")
  local md = table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n")
  assert_eq(vim.bo[b].modifiable, false)
  assert_true(md:find("session_e2e_lore_nvim", 1, true) ~= nil, "markdown missing session id")
  assert_true(md:find("完整上下文正文", 1, true) ~= nil, "markdown missing conversation content: " .. md)
  assert_eq(lore.last_selected().cwd, "/work/e2e-alpha", "last_selected cwd mismatch")
end)

vim.fn.delete(tmp_root, "rf")
log_line(string.format("SUMMARY: %d passed, %d failed", passed, #failures))
if #failures > 0 then
  vim.cmd("cquit!")
else
  vim.cmd("qa!")
end
