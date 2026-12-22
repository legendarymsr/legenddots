-- lua/launcher.lua — Tokyo Night fuzzy-finder launcher for Neovim, NX11WM, and NWC
--
-- Pure Lua, zero plugin dependencies. Works in three places:
--   :Launcher [cmd] / <leader>l   regular Neovim (runs TUI apps in a Neovim terminal)
--   :Nx11wm launcher / Alt+d      NX11WM X11 window manager
--   :Nwc launcher / <leader>wd / Alt+d   NWC Wayland compositor

local M = {}

local uv = vim.uv or vim.loop
local ns = vim.api.nvim_create_namespace("legenddots_launcher")

local C = {
  bg     = "#1a1b26",
  fg     = "#c0caf5",
  sel_bg = "#292e42",
  border = "#7aa2f7",
  prompt = "#bb9af7",
  match  = "#9ece6a",
  cyan   = "#7dcfff",
  muted  = "#565f89",
  warn   = "#e0af68",
}

local CACHE_TTL_NS = 15 * 1e9
local cache = {}
local state = nil

local function hl_setup()
  vim.api.nvim_set_hl(0, "LauncherNormal",   { fg = C.fg, bg = C.bg })
  vim.api.nvim_set_hl(0, "LauncherBorder",   { fg = C.border, bg = C.bg })
  vim.api.nvim_set_hl(0, "LauncherTitle",    { fg = C.border, bg = C.bg, bold = true })
  vim.api.nvim_set_hl(0, "LauncherPrompt",   { fg = C.prompt, bg = C.bg, bold = true })
  vim.api.nvim_set_hl(0, "LauncherSel",      { fg = C.fg, bg = C.sel_bg, bold = true })
  vim.api.nvim_set_hl(0, "LauncherMatch",    { fg = C.match, bg = C.bg, bold = true })
  vim.api.nvim_set_hl(0, "LauncherSelMatch", { fg = C.match, bg = C.sel_bg, bold = true })
  vim.api.nvim_set_hl(0, "LauncherBadgeApp", { fg = C.border, bg = C.bg })
  vim.api.nvim_set_hl(0, "LauncherBadgeTui", { fg = C.prompt, bg = C.bg })
  vim.api.nvim_set_hl(0, "LauncherBadgeBin", { fg = C.cyan, bg = C.bg })
  vim.api.nvim_set_hl(0, "LauncherBadgeRun", { fg = C.warn, bg = C.bg, bold = true })
  vim.api.nvim_set_hl(0, "LauncherDesc",     { fg = C.muted, bg = C.bg })
  vim.api.nvim_set_hl(0, "LauncherSelDesc",  { fg = C.muted, bg = C.sel_bg })
end

-- ── entry scanning (.desktop files + $PATH) ──────────────────────────────────

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function clean_exec(exec)
  -- Preserve literal %%, strip Desktop Entry field codes (%f, %u, %i, etc.)
  local s = exec:gsub("%%%%", "\0")
  s = s:gsub("%%[fFuUdDnNickvm]", "")
  s = s:gsub("%s+", " ")
  s = trim(s)
  return (s:gsub("%z", "%%"))
end

local function parse_desktop_file(path)
  local f = io.open(path, "r")
  if not f then return nil end

  local in_entry = false
  local fields = {}
  for line in f:lines() do
    local sec = line:match("^%s*%[([^%]]+)%]%s*$")
    if sec then
      if in_entry then break end
      in_entry = (sec == "Desktop Entry")
    elseif in_entry and not line:match("^%s*#") then
      local k, v = line:match("^%s*([A-Za-z0-9%-]+)%s*=%s*(.-)%s*$")
      if k and v and fields[k] == nil then
        fields[k] = v
      end
    end
  end
  f:close()

  if fields.Type ~= "Application" then return nil end
  if fields.NoDisplay == "true" or fields.Hidden == "true" then return nil end
  if not fields.Name or fields.Name == "" or not fields.Exec or fields.Exec == "" then return nil end
  if fields.TryExec and fields.TryExec ~= "" and vim.fn.executable(fields.TryExec) ~= 1 then
    return nil
  end

  local cmd = clean_exec(fields.Exec)
  if cmd == "" then return nil end

  local terminal = (fields.Terminal == "true")
  local desc = (fields.Comment and fields.Comment ~= "" and fields.Comment)
    or (fields.GenericName and fields.GenericName ~= "" and fields.GenericName)
    or cmd

  return {
    name = fields.Name,
    cmd = cmd,
    desc = desc,
    kind = terminal and "tui" or "app",
    terminal = terminal,
    is_desktop = true,
  }
end

local function desktop_dirs()
  local dirs, seen = {}, {}
  local function add(d)
    if not d or d == "" then return end
    d = d:gsub("/+$", "")
    if d ~= "" and not seen[d] then
      seen[d] = true
      dirs[#dirs + 1] = d
    end
  end

  local data_home = vim.env.XDG_DATA_HOME
  if data_home and data_home ~= "" then
    add(data_home .. "/applications")
  elseif vim.env.HOME and vim.env.HOME ~= "" then
    add(vim.env.HOME .. "/.local/share/applications")
  end

  local data_dirs = vim.env.XDG_DATA_DIRS
  if not data_dirs or data_dirs == "" then
    data_dirs = "/usr/local/share:/usr/share"
  end
  for dir in data_dirs:gmatch("[^:]+") do
    add(dir .. "/applications")
  end

  if vim.env.PREFIX and vim.env.PREFIX ~= "" then
    add(vim.env.PREFIX .. "/share/applications")
  end

  return dirs
end

local function scan_desktop()
  local entries, seen = {}, {}
  for _, dir in ipairs(desktop_dirs()) do
    local handle = uv.fs_scandir(dir)
    if handle then
      while true do
        local name, ftype = uv.fs_scandir_next(handle)
        if not name then break end
        if name:sub(-8) == ".desktop" and ftype ~= "directory" then
          local entry = parse_desktop_file(dir .. "/" .. name)
          if entry then
            local key = entry.name:lower()
            if not seen[key] then
              seen[key] = true
              entries[#entries + 1] = entry
            end
          end
        end
      end
    end
  end
  table.sort(entries, function(a, b) return a.name:lower() < b.name:lower() end)
  return entries, seen
end

local function scan_path(skip_names)
  local entries, seen = {}, {}
  local path_env = vim.env.PATH or ""
  local visited_dirs = {}

  for dir in path_env:gmatch("[^:]+") do
    dir = dir:gsub("/+$", "")
    if dir ~= "" and not visited_dirs[dir] then
      visited_dirs[dir] = true
      local handle = uv.fs_scandir(dir)
      if handle then
        while true do
          local name, ftype = uv.fs_scandir_next(handle)
          if not name then break end
          local key = name:lower()
          if name:sub(1, 1) ~= "." and not seen[name] and not (skip_names and skip_names[key]) then
            if ftype ~= "directory" then
              local full = dir .. "/" .. name
              local ok = uv.fs_access(full, "X")
              if ok then
                if ftype == "file" then
                  seen[name] = true
                  entries[#entries + 1] = {
                    name = name,
                    cmd = name,
                    desc = dir,
                    kind = "bin",
                    terminal = false,
                    is_desktop = false,
                  }
                else
                  local st = uv.fs_stat(full)
                  if st and st.type == "file" then
                    seen[name] = true
                    entries[#entries + 1] = {
                      name = name,
                      cmd = name,
                      desc = dir,
                      kind = "bin",
                      terminal = false,
                      is_desktop = false,
                    }
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  table.sort(entries, function(a, b) return a.name:lower() < b.name:lower() end)
  return entries
end

function M.collect_entries(mode, force)
  mode = mode or "tui"
  local now = uv.hrtime()
  local cached = cache[mode]
  if not force and cached and (now - cached.at) < CACHE_TTL_NS then
    return cached.entries
  end

  local entries
  if mode == "gui" then
    local apps, app_names = scan_desktop()
    local bins = scan_path(app_names)
    entries = apps
    for _, b in ipairs(bins) do
      entries[#entries + 1] = b
    end
  else
    entries = scan_path(nil)
  end

  cache[mode] = { at = now, entries = entries }
  return entries
end

-- ── fuzzy matching & scoring ─────────────────────────────────────────────────

local function is_boundary(text, i)
  if i == 1 then return true end
  local prev = text:sub(i - 1, i - 1)
  if prev:match("[%s%-%_%/%.:]") then return true end
  local cur = text:sub(i, i)
  if prev:match("%l") and cur:match("%u") then return true end
  return false
end

function M.fuzzy_match(query, text)
  if not query or query == "" then return 0, {} end
  if not text or text == "" then return nil, nil end

  local q = query:lower()
  local t = text:lower()
  local qlen, tlen = #q, #t
  if qlen > tlen then return nil, nil end

  -- Fast linear subsequence check before scoring
  local qi = 1
  for ti = 1, tlen do
    if t:byte(ti) == q:byte(qi) then
      qi = qi + 1
      if qi > qlen then break end
    end
  end
  if qi <= qlen then return nil, nil end

  -- Optimal subsequence alignment DP (small strings: fast and accurate)
  local NEG = -1e9
  local best = {}
  local prev_pos = {}
  for i = 1, qlen do
    best[i] = {}
    prev_pos[i] = {}
    for j = 1, tlen do
      best[i][j] = NEG
      prev_pos[i][j] = 0
    end
  end

  local q1 = q:byte(1)
  for j = 1, tlen do
    if t:byte(j) == q1 then
      local s = 10
      if j == 1 then s = s + 20 elseif is_boundary(text, j) then s = s + 16 end
      s = s - (j - 1) * 0.5
      best[1][j] = s
    end
  end

  for i = 2, qlen do
    local qb = q:byte(i)
    local run_best = NEG
    local run_j = 0
    for j = i, tlen do
      local cand = best[i - 1][j - 1]
      if cand > NEG / 2 then
        -- Non-consecutive best ending at k <= j - 1 decays by 1 per gap char
        if run_best > NEG / 2 then
          run_best = run_best - 1
        end
        if cand > run_best then
          run_best = cand
          run_j = j - 1
        end
      elseif run_best > NEG / 2 then
        run_best = run_best - 1
      end

      if t:byte(j) == qb then
        local score = NEG
        local pj = 0

        -- Consecutive transition
        local prev_adj = best[i - 1][j - 1]
        if prev_adj > NEG / 2 then
          score = prev_adj + 25
          pj = j - 1
        end

        -- Non-consecutive transition
        if run_best > NEG / 2 then
          local non_consec = run_best + 10
          if is_boundary(text, j) then non_consec = non_consec + 16 end
          if non_consec > score then
            score = non_consec
            pj = run_j
          end
        end

        best[i][j] = score
        prev_pos[i][j] = pj
      end
    end
  end

  local max_score, end_j = NEG, 0
  for j = qlen, tlen do
    if best[qlen][j] > max_score then
      max_score = best[qlen][j]
      end_j = j
    end
  end
  if end_j == 0 then return nil, nil end

  local positions = {}
  local cur_j = end_j
  for i = qlen, 1, -1 do
    positions[i] = cur_j
    cur_j = prev_pos[i][cur_j]
  end

  if t == q then
    max_score = max_score + 100
  elseif t:sub(1, qlen) == q then
    max_score = max_score + 25
  end
  max_score = max_score - tlen * 0.1

  return max_score, positions
end

function M.filter_entries(entries, query)
  local q = trim(query or "")
  local results = {}

  if q == "" then
    for _, e in ipairs(entries) do
      results[#results + 1] = { entry = e, score = 0, positions = {} }
    end
    return results
  end

  for _, e in ipairs(entries) do
    local score, pos = M.fuzzy_match(q, e.name)
    if score then
      if e.is_desktop then score = score + 8 end
      results[#results + 1] = { entry = e, score = score, positions = pos }
    elseif e.is_desktop then
      local cs = M.fuzzy_match(q, e.cmd)
      if cs then
        results[#results + 1] = { entry = e, score = cs - 25, positions = {} }
      elseif e.desc and e.desc ~= "" then
        local ds = M.fuzzy_match(q, e.desc)
        if ds then
          results[#results + 1] = { entry = e, score = ds - 40, positions = {} }
        end
      end
    end
  end

  table.sort(results, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    if #a.entry.name ~= #b.entry.name then return #a.entry.name < #b.entry.name end
    return a.entry.name:lower() < b.entry.name:lower()
  end)

  -- If the query has arguments (spaces) or no candidate matched, offer running it directly.
  if q:find("%s") or #results == 0 then
    table.insert(results, 1, {
      entry = {
        name = q,
        cmd = q,
        desc = "run command",
        kind = "run",
        terminal = false,
        is_desktop = false,
        is_raw = true,
      },
      score = 1e9,
      positions = {},
    })
  end

  return results
end

-- ── floating fuzzy-finder UI ─────────────────────────────────────────────────

local function close_ui()
  if not state then return end
  local s = state
  state = nil
  if s.augroup then pcall(vim.api.nvim_del_augroup_by_id, s.augroup) end
  pcall(vim.cmd, "stopinsert")
  if s.prompt_win and vim.api.nvim_win_is_valid(s.prompt_win) then
    pcall(vim.api.nvim_win_close, s.prompt_win, true)
  end
  if s.results_win and vim.api.nvim_win_is_valid(s.results_win) then
    pcall(vim.api.nvim_win_close, s.results_win, true)
  end
  if s.prev_win and vim.api.nvim_win_is_valid(s.prev_win) then
    pcall(vim.api.nvim_set_current_win, s.prev_win)
  end
end

M.close = close_ui

local function badge_hl(kind)
  if kind == "app" then return "LauncherBadgeApp"
  elseif kind == "tui" then return "LauncherBadgeTui"
  elseif kind == "run" then return "LauncherBadgeRun"
  end
  return "LauncherBadgeBin"
end

local function render_results()
  if not state then return end
  local s = state
  if not vim.api.nvim_buf_is_valid(s.results_buf) or not vim.api.nvim_win_is_valid(s.results_win) then
    return
  end

  local total = #s.filtered
  if total == 0 then
    s.sel = 0
    s.top = 1
  else
    if s.sel < 1 then s.sel = 1 end
    if s.sel > total then s.sel = total end
    if s.sel < s.top then s.top = s.sel end
    if s.sel >= s.top + s.max_results then
      s.top = s.sel - s.max_results + 1
    end
  end

  local lines = {}
  local hls = {}
  local w = s.width

  if total == 0 then
    lines[1] = "   No entries"
    hls[#hls + 1] = { 0, 0, -1, "LauncherDesc" }
  else
    local last = math.min(total, s.top + s.max_results - 1)
    for idx = s.top, last do
      local row = idx - s.top
      local item = s.filtered[idx]
      local e = item.entry
      local is_sel = (idx == s.sel)
      local prefix = is_sel and " ▸ " or "   "
      local badge = "[" .. (e.kind or "bin") .. "]"
      local name_str = e.name
      local max_name = math.max(12, math.floor(w * 0.55))
      if #name_str > max_name then
        name_str = name_str:sub(1, max_name - 1) .. "…"
      end

      local line = prefix .. name_str .. "  " .. badge
      local name_start = #prefix
      local badge_start = name_start + #name_str + 2
      local desc_start = nil

      if e.desc and e.desc ~= "" and e.desc ~= e.name then
        local avail = w - #line - 3
        if avail >= 8 then
          local d = e.desc
          if #d > avail then d = d:sub(1, avail - 1) .. "…" end
          desc_start = #line + 2
          line = line .. "  " .. d
        end
      end

      lines[row + 1] = line

      if is_sel then
        hls[#hls + 1] = { row, 0, -1, "LauncherSel" }
      end

      if item.positions and #item.positions > 0 then
        local mhl = is_sel and "LauncherSelMatch" or "LauncherMatch"
        for _, p in ipairs(item.positions) do
          if p <= #name_str then
            hls[#hls + 1] = { row, name_start + p - 1, name_start + p, mhl }
          end
        end
      end

      if not is_sel then
        hls[#hls + 1] = { row, badge_start, badge_start + #badge, badge_hl(e.kind) }
      end

      if desc_start then
        hls[#hls + 1] = { row, desc_start, -1, is_sel and "LauncherSelDesc" or "LauncherDesc" }
      end
    end
  end

  vim.bo[s.results_buf].modifiable = true
  vim.api.nvim_buf_set_lines(s.results_buf, 0, -1, false, lines)
  vim.bo[s.results_buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(s.results_buf, ns, 0, -1)
  for _, h in ipairs(hls) do
    local col_end = h[3] == -1 and #lines[h[1] + 1] or h[3]
    pcall(vim.api.nvim_buf_set_extmark, s.results_buf, ns, h[1], h[2], {
      end_col = col_end,
      hl_group = h[4],
      hl_eol = (h[3] == -1),
    })
  end

  if vim.api.nvim_win_is_valid(s.prompt_win) then
    local count_str = string.format(" %d / %d ", total, #s.entries)
    pcall(vim.api.nvim_win_set_config, s.prompt_win, {
      title = {
        { " " .. s.title .. " ", "LauncherTitle" },
        { count_str, "LauncherDesc" },
      },
      title_pos = "left",
    })
  end
end

local function update_query()
  if not state or not vim.api.nvim_buf_is_valid(state.prompt_buf) then return end
  local line = vim.api.nvim_buf_get_lines(state.prompt_buf, 0, 1, false)[1] or ""
  state.query = line
  state.filtered = M.filter_entries(state.entries, line)
  state.sel = #state.filtered > 0 and 1 or 0
  state.top = 1
  render_results()
end

local function move_sel(delta)
  if not state or #state.filtered == 0 then return end
  local n = #state.filtered
  local next_sel = state.sel + delta
  if next_sel < 1 then next_sel = n
  elseif next_sel > n then next_sel = 1 end
  state.sel = next_sel
  render_results()
end

local function autocomplete_cmd()
  if not state or state.sel < 1 or not state.filtered[state.sel] then return end
  local cmd = state.filtered[state.sel].entry.cmd
  if not cmd or cmd == "" then return end
  local text = cmd .. " "
  vim.api.nvim_buf_set_lines(state.prompt_buf, 0, -1, false, { text })
  vim.api.nvim_win_set_cursor(state.prompt_win, { 1, #text })
  update_query()
end

local function confirm()
  if not state then return end
  local s = state
  local entry
  if s.sel >= 1 and s.filtered[s.sel] then
    entry = s.filtered[s.sel].entry
  else
    local q = trim(s.query or "")
    if q ~= "" then
      entry = { name = q, cmd = q, desc = "run command", kind = "run", terminal = false, is_raw = true }
    end
  end
  local cb = s.on_select
  close_ui()
  if entry and cb then
    vim.schedule(function() cb(entry) end)
  end
end

function M.open(opts)
  opts = opts or {}
  if state then
    if state.prompt_win and vim.api.nvim_win_is_valid(state.prompt_win) then
      vim.api.nvim_set_current_win(state.prompt_win)
      vim.cmd("startinsert!")
      return
    end
    close_ui()
  end

  hl_setup()

  local mode = opts.mode or "tui"
  local title = opts.title or (mode == "gui" and "App Launcher" or "TUI Launcher")
  local entries = opts.entries or M.collect_entries(mode, opts.refresh)
  local on_select = opts.on_select or function(entry) M.launch_tui(entry.cmd) end

  local cols = vim.o.columns
  local rows = vim.o.lines - vim.o.cmdheight
  local width = math.max(30, math.min(72, math.floor(cols * 0.78)))
  local max_results = math.max(4, math.min(14, rows - 8))
  local total_h = 3 + max_results + 2
  local row = math.max(1, math.floor((rows - total_h) / 2))
  local col = math.max(0, math.floor((cols - width) / 2))

  local prev_win = vim.api.nvim_get_current_win()

  local results_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[results_buf].buftype = "nofile"
  vim.bo[results_buf].bufhidden = "wipe"
  vim.bo[results_buf].swapfile = false
  vim.bo[results_buf].filetype = "launcher-results"

  local prompt_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[prompt_buf].buftype = "nofile"
  vim.bo[prompt_buf].bufhidden = "wipe"
  vim.bo[prompt_buf].swapfile = false
  vim.bo[prompt_buf].filetype = "launcher-prompt"

  local footer = width >= 50
    and { { " ↑↓/C-jk move · Tab args · Enter run · Esc close ", "LauncherDesc" } }
    or { { " C-jk · Enter · Esc ", "LauncherDesc" } }

  local results_win = vim.api.nvim_open_win(results_buf, false, {
    relative = "editor",
    row = row + 3,
    col = col,
    width = width,
    height = max_results,
    style = "minimal",
    border = "rounded",
    focusable = false,
    footer = footer,
    footer_pos = "center",
    zindex = 60,
  })
  vim.wo[results_win].winhighlight = "Normal:LauncherNormal,FloatBorder:LauncherBorder,FloatFooter:LauncherDesc"
  vim.wo[results_win].wrap = false

  local prompt_win = vim.api.nvim_open_win(prompt_buf, true, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = 1,
    style = "minimal",
    border = "rounded",
    title = { { " " .. title .. " ", "LauncherTitle" } },
    title_pos = "left",
    zindex = 61,
  })
  vim.wo[prompt_win].winhighlight = "Normal:LauncherNormal,FloatBorder:LauncherBorder,FloatTitle:LauncherTitle"
  vim.wo[prompt_win].wrap = false
  vim.wo[prompt_win].statuscolumn = " %#LauncherPrompt#❯ "

  local augroup = vim.api.nvim_create_augroup("LegenddotsLauncher", { clear = true })

  state = {
    mode = mode,
    title = title,
    entries = entries,
    filtered = {},
    sel = 1,
    top = 1,
    query = "",
    width = width,
    max_results = max_results,
    prompt_buf = prompt_buf,
    prompt_win = prompt_win,
    results_buf = results_buf,
    results_win = results_win,
    prev_win = prev_win,
    on_select = on_select,
    augroup = augroup,
  }

  local function map(modes, lhs, rhs)
    vim.keymap.set(modes, lhs, rhs, { buffer = prompt_buf, nowait = true, silent = true })
  end

  map({ "i", "n" }, "<Down>",     function() move_sel(1) end)
  map({ "i", "n" }, "<Up>",       function() move_sel(-1) end)
  map({ "i", "n" }, "<C-j>",      function() move_sel(1) end)
  map({ "i", "n" }, "<C-k>",      function() move_sel(-1) end)
  map({ "i", "n" }, "<C-n>",      function() move_sel(1) end)
  map({ "i", "n" }, "<C-p>",      function() move_sel(-1) end)
  map({ "i", "n" }, "<PageDown>", function() move_sel(max_results) end)
  map({ "i", "n" }, "<PageUp>",   function() move_sel(-max_results) end)
  map({ "i", "n" }, "<C-d>",      function() move_sel(math.max(1, math.floor(max_results / 2))) end)
  map({ "i", "n" }, "<C-u>",      function() move_sel(-math.max(1, math.floor(max_results / 2))) end)
  map({ "i", "n" }, "<Tab>",      autocomplete_cmd)
  map({ "i", "n" }, "<CR>",       confirm)
  map({ "i", "n" }, "<Esc>",      close_ui)
  map({ "i", "n" }, "<C-c>",      close_ui)
  map({ "i", "n" }, "<C-q>",      close_ui)
  map("n",          "q",          close_ui)
  map({ "i", "n" }, "<C-r>", function()
    if not state then return end
    state.entries = M.collect_entries(state.mode, true)
    update_query()
  end)

  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, {
    group = augroup,
    buffer = prompt_buf,
    callback = update_query,
  })
  vim.api.nvim_create_autocmd({ "WinLeave", "BufWipeout" }, {
    group = augroup,
    buffer = prompt_buf,
    callback = close_ui,
  })

  update_query()
  vim.cmd("startinsert")
end

-- ── standalone Neovim TUI runner ─────────────────────────────────────────────

function M.launch_tui(cmd)
  cmd = trim(cmd or "")
  if cmd == "" then return end

  hl_setup()

  -- Open the command in a real second window: side by side on wide screens,
  -- stacked on narrow ones (Termux phones).
  if vim.o.columns >= 120 then
    vim.cmd("botright vsplit")
  else
    vim.cmd("botright split")
  end
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(win, buf)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false

  -- Let <Esc> reach TUI programs (htop, links, yazi, lazygit); <C-\><C-n> still leaves terminal mode.
  vim.keymap.set("t", "<Esc>", "<Esc>", { buffer = buf, noremap = true, silent = true })

  local function close_term()
    if vim.api.nvim_win_is_valid(win) and #vim.api.nvim_list_wins() > 1 then
      pcall(vim.api.nvim_win_close, win, true)
    end
    if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
  end

  -- Keep the window open after exit so output stays visible; q closes it.
  local function on_exit(_, code)
    vim.schedule(function()
      if not vim.api.nvim_buf_is_valid(buf) then return end
      if vim.api.nvim_get_current_buf() == buf then pcall(vim.cmd, "stopinsert") end
      vim.keymap.set("n", "q", close_term, { buffer = buf, nowait = true, silent = true })
      local msg = code == 0 and (cmd .. " finished, q to close")
        or (cmd .. (" exited %d, q to close"):format(code))
      vim.api.nvim_echo({ { msg, "LauncherBadgeRun" } }, false, {})
    end)
  end

  local job_id
  local ok, res = pcall(vim.fn.jobstart, { vim.o.shell, "-c", cmd }, { term = true, on_exit = on_exit })
  if ok and type(res) == "number" and res > 0 then
    job_id = res
  else
    job_id = vim.fn.termopen({ vim.o.shell, "-c", cmd }, { on_exit = on_exit })
  end

  if not job_id or job_id <= 0 then
    close_term()
    vim.notify("launcher: could not run " .. cmd, vim.log.levels.ERROR)
    return
  end

  vim.cmd("startinsert")
end

function M.open_tui(cmd)
  cmd = trim(cmd or "")
  if cmd ~= "" then
    M.launch_tui(cmd)
    return
  end
  M.open({
    mode = "tui",
    title = "TUI Launcher",
    on_select = function(entry) M.launch_tui(entry.cmd) end,
  })
end

return M
