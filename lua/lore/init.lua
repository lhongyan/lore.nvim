local M = {}

local defaults = {
  command = "lore",
  args = {},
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
    placement = "current",
  },
  keymaps = {
    open = false,
    close = "<C-q>",
    close_preview = "q",
    copy_id = "yc",
    copy_resume = "yr",
    copy_cwd = "yC",
  },
  pick_on_enter = true,
  open_on_enter = true,
  on_exit = nil,
  on_select = nil,
}

local state = {
  win = nil,
  buf = nil,
  job = nil,
  prev_buf = nil,
  prev_win = nil,
  floating = false,
  last_selected = nil,
  gen = 0,
}

local function deep_copy(t)
  if type(t) ~= "table" then
    return t
  end
  local out = {}
  for k, v in pairs(t) do
    out[k] = deep_copy(v)
  end
  return out
end

local function merge(base, override)
  local out = deep_copy(base)
  if type(override) ~= "table" then
    return out
  end
  for k, v in pairs(override) do
    if type(v) == "table" and type(out[k]) == "table" then
      out[k] = merge(out[k], v)
    else
      out[k] = deep_copy(v)
    end
  end
  return out
end

M.config = deep_copy(defaults)

function M.setup(opts)
  M.config = merge(defaults, opts or {})
  if type(M.config.keymaps.open) == "string" and M.config.keymaps.open ~= "" then
    vim.keymap.set("n", M.config.keymaps.open, function()
      M.open()
    end, { desc = "Open lore session search" })
  end
  return M.config
end

local function split_words(s)
  return vim.split(s, "%s+", { trimempty = true })
end

local function append_args(out, extra)
  if type(extra) == "string" then
    vim.list_extend(out, split_words(extra))
  elseif type(extra) == "table" then
    vim.list_extend(out, extra)
  end
end

local function build_tui_argv(query, opts, result_file)
  local cmd = {}
  if type(M.config.command) == "table" then
    vim.list_extend(cmd, M.config.command)
  else
    table.insert(cmd, M.config.command)
  end
  append_args(cmd, M.config.args)
  if opts and opts.extra_args ~= nil then
    append_args(cmd, opts.extra_args)
  end
  if type(query) == "string" and query ~= "" then
    table.insert(cmd, "--query")
    table.insert(cmd, query)
  end
  if result_file then
    table.insert(cmd, "--result-file")
    table.insert(cmd, result_file)
    local pick_on_enter = opts and opts.pick_on_enter
    if pick_on_enter == nil then
      pick_on_enter = M.config.pick_on_enter
    end
    if pick_on_enter ~= false then
      table.insert(cmd, "--pick-on-enter")
    end
  end
  return cmd
end

local function cli_argv(subargs)
  local cmd = {}
  if type(M.config.command) == "table" then
    vim.list_extend(cmd, M.config.command)
  else
    table.insert(cmd, M.config.command)
  end
  append_args(cmd, M.config.args)
  vim.list_extend(cmd, subargs)
  return cmd
end

local function run_cli(subargs, timeout_ms)
  local ok, proc = pcall(function()
    return vim.system(cli_argv(subargs), { text = true }):wait(timeout_ms or 30000)
  end)
  if not ok then
    return { code = -1, stdout = "", stderr = tostring(proc) }
  end
  return proc
end

local function calc_float_rect()
  local f = M.config.floater
  local border = f.border ~= "none"
  local extra = border and 2 or 0
  local lines = vim.o.lines - vim.o.cmdheight
  local columns = vim.o.columns
  local width = math.max(20, math.floor(columns * f.width) - extra)
  local height = math.max(5, math.floor(lines * f.height) - extra)
  width = math.min(width, math.max(20, columns - extra))
  height = math.min(height, math.max(5, lines - extra))
  local total_w = width + extra
  local total_h = height + extra
  local col = math.max(0, math.floor((columns - total_w) * f.x))
  local row = math.max(0, math.floor((lines - total_h) * f.y))
  return width, height, row, col
end

local function close_state()
  local win, buf, prev_buf, prev_win, floating = state.win, state.buf, state.prev_buf, state.prev_win, state.floating
  state.win = nil
  state.buf = nil
  state.job = nil
  state.prev_buf = nil
  state.prev_win = nil
  state.floating = false
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  if floating then
    if buf and vim.api.nvim_buf_is_valid(buf) then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  elseif prev_buf and prev_win and vim.api.nvim_win_is_valid(prev_win) and vim.api.nvim_buf_is_valid(prev_buf) then
    pcall(vim.api.nvim_win_set_buf, prev_win, prev_buf)
  end
end

function M.close()
  local job = state.job
  state.gen = state.gen + 1
  if job then
    pcall(vim.fn.jobstop, job)
  end
  close_state()
end

function M.is_open()
  return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

local function setup_tui_buffer_maps(buf)
  local close_key = M.config.keymaps.close
  local function close()
    M.close()
  end
  if type(close_key) == "string" and close_key ~= "" then
    vim.keymap.set("t", close_key, close, { buffer = buf, silent = true, desc = "Close lore" })
    vim.keymap.set("n", close_key, close, { buffer = buf, silent = true, desc = "Close lore" })
  end
  vim.keymap.set("n", "q", close, { buffer = buf, silent = true, desc = "Close lore" })
  vim.keymap.set("n", "<Esc>", close, { buffer = buf, silent = true, desc = "Close lore" })
end

local function read_selection_result(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  pcall(vim.fn.delete, path)
  if not ok or not lines or #lines == 0 then
    return nil
  end
  local ok2, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if ok2 and type(decoded) == "table" and type(decoded.id) == "string" and decoded.id ~= "" then
    return decoded
  end
  return nil
end

local function find_buffer_by_name(name)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b) == name then
      return b
    end
  end
  return nil
end

local function yank_value(text, label)
  vim.fn.setreg('"', text)
  pcall(vim.fn.setreg, "+", text)
  vim.notify(("lore: 已复制%s"):format(label))
end

local function parse_markdown_id(content, fallback)
  local id = content:match("会话 ID:%s*`([^`]+)`")
  if id and id ~= "" then
    return id
  end
  return fallback
end

local function setup_preview_maps(buf, sid, cwd)
  local km = M.config.keymaps
  local function setmap(key, fn, desc)
    if type(key) == "string" and key ~= "" then
      vim.keymap.set("n", key, fn, { buffer = buf, silent = true, nowait = true, desc = desc })
    end
  end
  setmap(km.close_preview, function()
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end, "关闭 lore 会话预览")
  setmap(km.copy_id, function()
    yank_value(sid, "会话 ID: " .. sid)
  end, "复制会话 ID")
  if cwd and cwd ~= "" then
    setmap(km.copy_cwd, function()
      yank_value(cwd, "工作目录: " .. cwd)
    end, "复制会话工作目录")
  end
  setmap(km.copy_resume, function()
    local cached = vim.b[buf].lore_resume_cmd
    if type(cached) == "string" and cached ~= "" then
      yank_value(cached, "恢复命令: " .. cached)
      return
    end
    local res = run_cli({ "resume", sid, "--print-command" }, 10000)
    if res.code == 0 and res.stdout and vim.trim(res.stdout) ~= "" then
      local cmd_str = vim.trim(res.stdout)
      vim.api.nvim_buf_set_var(buf, "lore_resume_cmd", cmd_str)
      yank_value(cmd_str, "恢复命令: " .. cmd_str)
    else
      vim.notify("lore resume 命令获取失败: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
    end
  end, "复制恢复会话命令")
end

function M.show(session_ref, opts)
  opts = opts or {}
  local ref = session_ref
  if (type(ref) ~= "string" or ref == "") and type(state.last_selected) == "table" then
    ref = state.last_selected.id
  end
  if type(ref) ~= "string" or ref == "" then
    vim.notify("lore: 请提供会话 ID（或先在 :Lore 中选中一个会话）", vim.log.levels.WARN)
    return nil
  end

  local res = run_cli({ "export", ref, "--stdout" }, 30000)
  if res.code ~= 0 or not res.stdout or vim.trim(res.stdout) == "" then
    local msg = vim.trim(res.stderr or "")
    if msg == "" then
      msg = "未找到会话或导出为空: " .. ref
    end
    vim.notify("lore export 失败: " .. msg, vim.log.levels.ERROR)
    return nil
  end

  local meta = opts.meta
  if not meta and type(state.last_selected) == "table" and state.last_selected.id == ref then
    meta = state.last_selected
  end
  local content = res.stdout
  local sid = (meta and meta.id) or parse_markdown_id(content, ref)
  local cwd = meta and meta.cwd or content:match("工作目录:%s*`([^`]+)`")
  local title = meta and meta.title or content:match("^# ([^\n]+)")
  local bufname = "lore://" .. sid .. ".md"

  local buf = find_buffer_by_name(bufname)
  if not buf then
    buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, bufname)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].swapfile = false
  end
  vim.bo[buf].modifiable = true
  local lines = vim.split(content, "\n", { plain = true })
  if #lines > 0 and lines[#lines] == "" then
    table.remove(lines)
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].modified = false
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_set_var(buf, "lore_session_id", sid)
  if cwd then
    vim.api.nvim_buf_set_var(buf, "lore_cwd", cwd)
  end
  if title then
    vim.api.nvim_buf_set_var(buf, "lore_title", title)
  end
  setup_preview_maps(buf, sid, cwd)

  local placement = opts.placement or M.config.preview.placement
  if placement == "split" then
    vim.cmd("split")
  elseif placement == "vsplit" then
    vim.cmd("vsplit")
  elseif opts.win and vim.api.nvim_win_is_valid(opts.win) then
    vim.api.nvim_set_current_win(opts.win)
  end
  vim.api.nvim_set_current_buf(buf)
  pcall(vim.api.nvim_win_set_cursor, 0, { 1, 0 })
  vim.cmd("normal! zz")
  return buf
end

function M.last_selected()
  return state.last_selected
end

function M.toggle(query, opts)
  if M.is_open() then
    M.close()
  else
    M.open(query, opts)
  end
end

function M.open(query, opts)
  if type(query) == "table" and opts == nil then
    opts = query
    query = opts.query
  end
  opts = opts or {}
  local origin_win = vim.api.nvim_get_current_win()
  if M.is_open() then
    vim.api.nvim_set_current_win(state.win)
    vim.cmd("startinsert")
    return
  end

  local result_file = vim.fn.tempname() .. ".json"
  local argv = build_tui_argv(query, opts, result_file)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false

  local floating = M.config.floater.enabled
  local win
  if floating then
    local width, height, row, col = calc_float_rect()
    win = vim.api.nvim_open_win(buf, true, {
      relative = "editor",
      width = width,
      height = height,
      row = row,
      col = col,
      style = "minimal",
      border = M.config.floater.border,
      title = M.config.floater.title,
      title_pos = M.config.floater.title_pos,
    })
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].signcolumn = "no"
    vim.wo[win].wrap = false
    vim.wo[win].winhighlight = "Normal:NormalFloat,FloatBorder:FloatBorder"
  else
    win = vim.api.nvim_get_current_win()
    state.prev_buf = vim.api.nvim_win_get_buf(win)
  end

  state.gen = state.gen + 1
  local gen = state.gen
  state.win = win
  state.buf = buf
  state.floating = floating
  state.prev_win = origin_win
  if not floating then
    vim.api.nvim_win_set_buf(win, buf)
  end

  local job = vim.fn.termopen(argv, {
    on_exit = function(_, code)
      vim.schedule(function()
        if state.gen == gen and state.buf == buf then
          close_state()
        end
        local selected = read_selection_result(result_file)
        if selected then
          state.last_selected = selected
        end
        local cfg = M.config
        if type(cfg.on_select) == "function" then
          local ok, err = pcall(cfg.on_select, selected, code)
          if not ok then
            vim.notify("lore on_select error: " .. tostring(err), vim.log.levels.ERROR)
          end
        end
        if type(opts.on_select) == "function" then
          pcall(opts.on_select, selected, code)
        end
        if type(cfg.on_exit) == "function" then
          pcall(cfg.on_exit, code)
        end
        local open_on_enter = opts.open_on_enter
        if open_on_enter == nil then
          open_on_enter = cfg.open_on_enter
        end
        if selected and selected.action == "open" and open_on_enter then
          local target_win = origin_win
          if target_win and vim.api.nvim_win_is_valid(target_win) then
            pcall(vim.api.nvim_set_current_win, target_win)
          end
          M.show(selected.id, { meta = selected })
        end
      end)
    end,
  })
  if job <= 0 then
    close_state()
    vim.notify("lore: 启动命令失败: " .. table.concat(argv, " "), vim.log.levels.ERROR)
    return
  end
  state.job = job
  vim.bo[buf].filetype = "lore"
  setup_tui_buffer_maps(buf)
  vim.cmd("startinsert")
end

return M
