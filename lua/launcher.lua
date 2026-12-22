-- lua/launcher.lua: Tokyo Night fuzzy launcher for Neovim, NX11WM and NWC
local M = {}
local uv = vim.uv or vim.loop
local ns = vim.api.nvim_create_namespace("launcher")
local st

local function hl()
  for k, v in pairs({
    Normal = { fg = "#c0caf5", bg = "#1a1b26" }, Border = { fg = "#7aa2f7", bg = "#1a1b26" },
    Prompt = { fg = "#bb9af7", bold = true }, Sel = { bg = "#292e42", bold = true },
    Match = { fg = "#9ece6a", bold = true }, Desc = { fg = "#565f89" },
  }) do vim.api.nvim_set_hl(0, "Launcher" .. k, v) end
end

local function desktop(path)
  local f, e, on = io.open(path), {}, false
  if not f then return end
  for l in f:lines() do
    local s = l:match("^%[(.+)%]")
    if s then if on then break end on = s == "Desktop Entry"
    elseif on then
      local k, v = l:match("^([%w%-]+)%s*=%s*(.-)%s*$")
      if k and e[k] == nil then e[k] = v end
    end
  end
  f:close()
  if e.Type ~= "Application" or e.NoDisplay == "true" or e.Hidden == "true" or not e.Name or not e.Exec then return end
  if e.TryExec and vim.fn.executable(e.TryExec) ~= 1 then return end
  local cmd = vim.trim(e.Exec:gsub("%%[fFuUdDnNickvm]", ""):gsub("%s+", " "))
  return { name = e.Name, cmd = cmd, desc = e.Comment or e.GenericName or cmd, terminal = e.Terminal == "true" }
end

local function scan(dirs, fn)
  for _, d in ipairs(dirs) do
    for name, t in vim.fs.dir(d) do fn(d, name, t) end
  end
end

function M.collect_entries(mode)
  local out, seen = {}, {}
  if mode == "gui" then
    local dirs = { (vim.env.XDG_DATA_HOME or (vim.env.HOME .. "/.local/share")) .. "/applications" }
    for d in (vim.env.XDG_DATA_DIRS or "/usr/local/share:/usr/share"):gmatch("[^:]+") do dirs[#dirs + 1] = d .. "/applications" end
    if vim.env.PREFIX then dirs[#dirs + 1] = vim.env.PREFIX .. "/share/applications" end
    scan(dirs, function(d, n)
      local e = n:match("%.desktop$") and desktop(d .. "/" .. n)
      if e and not seen[e.name:lower()] then seen[e.name:lower()] = true; out[#out + 1] = e end
    end)
  end
  scan(vim.split(vim.env.PATH or "", ":", { trimempty = true }), function(d, n)
    if not seen[n:lower()] and n:sub(1, 1) ~= "." and vim.fn.executable(d .. "/" .. n) == 1 then
      seen[n:lower()] = true; out[#out + 1] = { name = n, cmd = n, desc = d }
    end
  end)
  return out
end

local function close()
  if not st then return end
  for _, w in ipairs({ st.pwin, st.rwin }) do pcall(vim.api.nvim_win_close, w, true) end
  st = nil
  vim.cmd("stopinsert")
end

local function render()
  local q = vim.api.nvim_buf_get_lines(st.pbuf, 0, 1, false)[1] or ""
  if q ~= st.q then
    st.q, st.sel = q, 1
    if q == "" then st.res, st.pos = st.entries, {}
    else
      local r = vim.fn.matchfuzzypos(st.entries, q, { key = "name" })
      st.res, st.pos = r[1], r[2]
    end
  end
  local lines, h = {}, st.height
  st.top = math.max(1, math.min(st.top or 1, st.sel, #st.res - h + 1))
  if st.sel >= st.top + h then st.top = st.sel - h + 1 end
  for i = st.top, math.min(#st.res, st.top + h - 1) do
    local e = st.res[i]
    lines[#lines + 1] = " " .. e.name .. "  " .. e.desc
  end
  if #lines == 0 then lines = { q == "" and " (nothing)" or " run: " .. q } end
  vim.api.nvim_buf_set_lines(st.rbuf, 0, -1, false, lines)
  vim.api.nvim_buf_clear_namespace(st.rbuf, ns, 0, -1)
  for i = st.top, math.min(#st.res, st.top + h - 1) do
    local row, e = i - st.top, st.res[i]
    vim.api.nvim_buf_add_highlight(st.rbuf, ns, "LauncherDesc", row, #e.name + 3, -1)
    for _, c in ipairs(st.pos[i] or {}) do
      local b = vim.fn.byteidx(e.name, c) + 1
      vim.api.nvim_buf_add_highlight(st.rbuf, ns, "LauncherMatch", row, b, b + 1)
    end
    if i == st.sel then vim.api.nvim_buf_add_highlight(st.rbuf, ns, "LauncherSel", row, 0, -1) end
  end
end

local function move(d) st.sel = math.max(1, math.min(#st.res, st.sel + d)); render() end

function M.open(opts)
  opts = opts or {}
  if st then close() end
  hl()
  local w = math.min(80, vim.o.columns - 4)
  local h = math.min(15, vim.o.lines - 8)
  local col, row = math.floor((vim.o.columns - w) / 2), math.floor((vim.o.lines - h - 3) / 2)
  local win = { relative = "editor", width = w, col = col, style = "minimal", border = "rounded" }
  st = { entries = opts.entries or M.collect_entries(opts.mode), height = h, on_select = opts.on_select or function(e) M.launch_tui(e.cmd) end }
  st.pbuf, st.rbuf = vim.api.nvim_create_buf(false, true), vim.api.nvim_create_buf(false, true)
  st.pwin = vim.api.nvim_open_win(st.pbuf, true, vim.tbl_extend("force", win,
    { row = row, height = 1, title = " " .. (opts.title or "Launcher") .. " ", title_pos = "center" }))
  st.rwin = vim.api.nvim_open_win(st.rbuf, false, vim.tbl_extend("force", win, { row = row + 3, height = h, focusable = false }))
  for _, x in ipairs({ st.pwin, st.rwin }) do
    vim.wo[x].winhighlight = "Normal:LauncherNormal,FloatBorder:LauncherBorder,FloatTitle:LauncherBorder"
  end
  vim.api.nvim_buf_set_extmark(st.pbuf, ns, 0, 0, { virt_text = { { "> ", "LauncherPrompt" } }, virt_text_pos = "inline", right_gravity = false })
  local function map(lhs, fn) vim.keymap.set({ "i", "n" }, lhs, fn, { buffer = st.pbuf, nowait = true }) end
  map("<Down>", function() move(1) end); map("<C-j>", function() move(1) end); map("<C-n>", function() move(1) end)
  map("<Up>", function() move(-1) end); map("<C-k>", function() move(-1) end); map("<C-p>", function() move(-1) end)
  map("<Esc>", close); map("<C-c>", close)
  map("<Tab>", function()
    local e = st.res[st.sel]
    if e then vim.api.nvim_buf_set_lines(st.pbuf, 0, 1, false, { e.cmd .. " " }); vim.cmd("startinsert!") end
  end)
  map("<CR>", function()
    local e, q, cb = st.res[st.sel], vim.trim(st.q or ""), st.on_select
    if not e and q == "" then return end
    if not e or q:find(" ") then e = { name = q, cmd = q, desc = "", terminal = true } end
    close()
    vim.schedule(function() cb(e) end)
  end)
  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, { buffer = st.pbuf, callback = render })
  vim.api.nvim_create_autocmd("WinLeave", { buffer = st.pbuf, once = true, callback = close })
  render()
  vim.cmd("startinsert")
end

-- Separate terminal: new Termux session, desktop terminal window, or a tab on a bare TTY.
local function hold(cmd)
  return cmd .. "; printf '\\n[%s exited %d, Enter to close] ' " .. vim.fn.shellescape(cmd) .. " $?; read -r _"
end

function M.terminal_argv(cmd)
  local wrapped, gui = hold(cmd), vim.env.WAYLAND_DISPLAY or vim.env.DISPLAY
  if not gui and (vim.env.TERMUX_VERSION or uv.fs_stat("/data/data/com.termux/files/usr")) then
    return { "am", "startservice", "--user", "0", "-n", "com.termux/com.termux.app.RunCommandService",
      "-a", "com.termux.RUN_COMMAND",
      "--es", "com.termux.RUN_COMMAND_PATH", "/data/data/com.termux/files/usr/bin/sh",
      "--esa", "com.termux.RUN_COMMAND_ARGUMENTS", "-c," .. wrapped:gsub(",", "\\,"),
      "--es", "com.termux.RUN_COMMAND_WORKDIR", vim.fn.getcwd(),
      "--ez", "com.termux.RUN_COMMAND_BACKGROUND", "false",
      "--es", "com.termux.RUN_COMMAND_SESSION_ACTION", "0" }, "termux"
  end
  if not gui then return nil end
  local list = vim.env.WAYLAND_DISPLAY and { "foot", "st" } or { "st", "foot" }
  vim.list_extend(list, { "alacritty", "kitty", "wezterm", "ghostty", "urxvt", "xterm", "x-terminal-emulator" })
  if vim.env.TERMINAL and vim.env.TERMINAL ~= "" then table.insert(list, 1, vim.env.TERMINAL) end
  for _, t in ipairs(list) do
    if vim.fn.executable(t) == 1 then
      local base = vim.fs.basename(t)
      local flag = (base == "foot" or base == "kitty") and {} or base == "wezterm" and { "start", "--" } or { "-e" }
      return vim.list_extend(vim.list_extend({ t }, flag), { "sh", "-c", wrapped }), "desktop"
    end
  end
end

function M.launch_tui(cmd)
  cmd = vim.trim(cmd or "")
  if cmd == "" then return end
  local argv, kind = M.terminal_argv(cmd)
  if argv then
    if kind == "desktop" then return vim.fn.jobstart(argv, { detach = true }) end
    local out = vim.fn.system(argv)
    if vim.v.shell_error == 0 and not out:find("Error") then return end
    vim.notify("launcher: am startservice failed; add 'allow-external-apps = true' to ~/.termux/termux.properties"
      .. " and run termux-reload-settings. Opening in a tab.", vim.log.levels.WARN)
  end
  vim.cmd("tabnew")
  vim.fn.jobstart({ vim.o.shell, "-c", hold(cmd) }, { term = true })
  vim.keymap.set("t", "<Esc>", "<Esc>", { buffer = 0 })
  vim.cmd("startinsert")
end

function M.open_tui(cmd)
  if cmd and vim.trim(cmd) ~= "" then return M.launch_tui(cmd) end
  M.open({ title = "Launcher" })
end

return M
