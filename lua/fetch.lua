-- :Fetch — fastfetch-style Neovim sysinfo float (Tokyo Night)

local M = {}

local C = {
  logo   = "#bb9af7",
  title  = "#9ece6a",
  key    = "#7aa2f7",
  value  = "#c0caf5",
  sep    = "#565f89",
  border = "#7aa2f7",
  bg     = "#1a1b26",
}

local LOGO = {
  "███╗   ██╗",
  "████╗  ██║",
  "██╔██╗ ██║",
  "██║╚██╗██║",
  "██║ ╚████║",
  "╚═╝  ╚═══╝",
}

local win, buf

local function hl_setup()
  vim.api.nvim_set_hl(0, "FetchLogo",   { fg = C.logo, bg = C.bg })
  vim.api.nvim_set_hl(0, "FetchTitle",  { fg = C.title, bg = C.bg, bold = true })
  vim.api.nvim_set_hl(0, "FetchKey",    { fg = C.key, bg = C.bg })
  vim.api.nvim_set_hl(0, "FetchValue",  { fg = C.value, bg = C.bg })
  vim.api.nvim_set_hl(0, "FetchSep",    { fg = C.sep, bg = C.bg })
  vim.api.nvim_set_hl(0, "FetchBorder", { fg = C.border, bg = C.bg })
  vim.api.nvim_set_hl(0, "FetchNormal", { fg = C.value, bg = C.bg })
end

local function tilde(path)
  if not path or path == "" then
    return "n/a"
  end
  local home = vim.env.HOME
  if home and home ~= "" and vim.startswith(path, home) then
    return "~" .. path:sub(#home + 1)
  end
  return path
end

local function nvim_version()
  local v = vim.version()
  local s = string.format("%d.%d.%d", v.major, v.minor, v.patch)
  if type(v.prerelease) == "string" and v.prerelease ~= "" then
    s = s .. "-" .. v.prerelease
  end
  return s
end

local function user_host()
  local user = vim.env.USER or vim.env.LOGNAME or vim.fn.expand("$USER")
  if not user or user == "" or user == "$USER" then
    user = "user"
  end
  local host
  local uv = vim.uv or vim.loop
  if uv and uv.os_gethostname then
    host = uv.os_gethostname()
  end
  if not host or host == "" then
    host = vim.fn.hostname()
  end
  if not host or host == "" then
    host = "localhost"
  end
  return user .. "@" .. host
end

local function plugin_info()
  local ok, lazy = pcall(require, "lazy")
  if ok and lazy.stats then
    local s = lazy.stats()
    local n = s.count or 0
    return string.format("%d (%s)", n, "lazy.nvim"), s
  end

  if _G.packer_plugins then
    local n = 0
    for _ in pairs(_G.packer_plugins) do
      n = n + 1
    end
    return n .. " (packer.nvim)", nil
  end

  if vim.pack and type(vim.pack.get) == "function" then
    local pok, packs = pcall(vim.pack.get)
    if pok and type(packs) == "table" and #packs > 0 then
      return #packs .. " (vim.pack)", nil
    end
  end

  if vim.g.plugs then
    local n = 0
    for _ in pairs(vim.g.plugs) do
      n = n + 1
    end
    return n .. " (vim-plug)", nil
  end

  local paq_ok = pcall(require, "paq")
  if paq_ok then
    return "paq-nvim", nil
  end

  local mini_ok = pcall(require, "mini.deps")
  if mini_ok then
    return "mini.deps", nil
  end

  return "n/a", nil
end

local function colorscheme()
  local name = vim.g.colors_name
  if type(name) == "string" and name ~= "" then
    return name
  end
  return "n/a"
end

local MASON_TO_LSP = {
  ["lua-language-server"] = "lua_ls",
  ["bash-language-server"] = "bashls",
  ["rust-analyzer"] = "rust_analyzer",
  ["typescript-language-server"] = "ts_ls",
  ["dockerfile-language-server"] = "dockerls",
  ["yaml-language-server"] = "yamlls",
  ["vim-language-server"] = "vimls",
  ["css-lsp"] = "cssls",
  ["html-lsp"] = "html",
  ["json-lsp"] = "jsonls",
  ["emmet-ls"] = "emmet_ls",
  ["tailwindcss-language-server"] = "tailwindcss",
  ["vue-language-server"] = "vue_ls",
}

local function lsp_add(set, name)
  if type(name) ~= "string" then
    return
  end
  name = name:match("^%s*(.-)%s*$")
  if name == "" or name == "*" then
    return
  end
  set[name] = true
end

local function mason_lsp_name(pkg_name, pkg)
  if pkg then
    local spec = pkg.spec or pkg
    local neovim = spec.neovim or (spec.metadata and spec.metadata.neovim)
    if type(neovim) == "table" and type(neovim.lspconfig) == "string" then
      return neovim.lspconfig
    end
  end
  return MASON_TO_LSP[pkg_name] or pkg_name
end

local function mason_is_lsp(pkg)
  if not pkg then
    return false
  end
  local spec = pkg.spec or pkg
  local cats = spec.categories or spec.category
  if type(cats) == "string" then
    cats = { cats }
  end
  if type(cats) == "table" then
    for _, c in ipairs(cats) do
      if type(c) == "string" and c:lower() == "lsp" then
        return true
      end
    end
    return false
  end
  -- no category metadata: keep known language-server packages
  local name = pkg.name or ""
  return MASON_TO_LSP[name] ~= nil or name:find("language-server", 1, true) ~= nil
end

-- Configured/enabled servers, de-duplicated across Neovim 0.11+ enable/config,
-- lspconfig setups, and Mason-installed language servers.
local function configured_servers()
  local set = {}

  if vim.lsp and vim.lsp._enabled_configs then
    local ok, cfgs = pcall(function() return vim.lsp._enabled_configs end)
    if ok and type(cfgs) == "table" then
      for name, _ in pairs(cfgs) do
        lsp_add(set, name)
      end
    end
  end

  if vim.lsp and type(vim.lsp.is_enabled) == "function" then
    local files = vim.api.nvim_get_runtime_file("lsp/*.lua", true)
    for _, f in ipairs(files) do
      local name = f:match("lsp[/\\]([^/\\]+)%.lua$")
      if name then
        local en = false
        local ok, result = pcall(vim.lsp.is_enabled, name)
        if ok then
          en = result and true or false
        end
        if en then
          lsp_add(set, name)
        end
      end
    end
  end

  if vim.lsp and type(vim.lsp.config) == "table" then
    local cfgs = rawget(vim.lsp.config, "_configs")
    if type(cfgs) == "table" then
      for name, _ in pairs(cfgs) do
        lsp_add(set, name)
      end
    end
  end

  do
    local ok, configs = pcall(require, "lspconfig.configs")
    if ok and type(configs) == "table" then
      for name, cfg in pairs(configs) do
        if type(cfg) == "table" and cfg.manager then
          lsp_add(set, name)
        end
      end
    end
  end

  do
    local ok, mr = pcall(require, "mason-registry")
    if ok and mr.get_installed_package_names then
      local pok, names = pcall(mr.get_installed_package_names)
      if pok and type(names) == "table" then
        for _, pkg_name in ipairs(names) do
          local pkg
          pcall(function() pkg = mr.get_package(pkg_name) end)
          if mason_is_lsp(pkg) or MASON_TO_LSP[pkg_name] then
            lsp_add(set, mason_lsp_name(pkg_name, pkg))
          end
        end
      end
    end
  end

  return set
end

local function attached_lsp_names()
  local ok, list
  if vim.lsp.get_clients then
    ok, list = pcall(vim.lsp.get_clients, { bufnr = 0 })
  elseif vim.lsp.get_active_clients then
    ok, list = pcall(vim.lsp.get_active_clients, { bufnr = 0 })
  end
  if not ok or type(list) ~= "table" then
    return {}
  end
  local names, seen = {}, {}
  for _, c in ipairs(list) do
    local name = c.name or (c.id and tostring(c.id))
    if name and not seen[name] then
      seen[name] = true
      table.insert(names, name)
    end
  end
  return names
end

local function lsp_clients()
  local set = configured_servers()
  local total = 0
  for _ in pairs(set) do
    total = total + 1
  end
  local attached = attached_lsp_names()

  if #attached > 0 and total > 0 then
    return table.concat(attached, ", ") .. " (" .. total .. " total)"
  elseif #attached > 0 then
    return table.concat(attached, ", ")
  elseif total == 0 then
    return "none"
  elseif total == 1 then
    return "1 server"
  else
    return total .. " servers"
  end
end

local function ts_parsers()
  local ok, installed = pcall(function()
    local nts = require("nvim-treesitter")
    if nts.get_installed then
      return nts.get_installed()
    end
  end)
  if ok and type(installed) == "table" then
    return tostring(#installed)
  end

  local ok2, list = pcall(function()
    return require("nvim-treesitter.info").installed_parsers()
  end)
  if ok2 and type(list) == "table" then
    return tostring(#list)
  end

  local files = vim.api.nvim_get_runtime_file("parser/*", true)
  local seen, n = {}, 0
  for _, f in ipairs(files) do
    local name = f:match("parser[/\\]([^/\\]+)%.%w+$")
    if name and not seen[name] then
      seen[name] = true
      n = n + 1
    end
  end
  return tostring(n)
end

local function lua_modules()
  local n = 0
  for _ in pairs(package.loaded) do
    n = n + 1
  end
  return n
end

local function os_name()
  local uv = vim.uv or vim.loop
  local uname = uv and uv.os_uname and uv.os_uname() or {}
  local sys = uname.sysname or "unknown"

  if sys == "Linux" then
    if vim.env.PREFIX and tostring(vim.env.PREFIX):find("com.termux", 1, true) then
      return "Android (Termux)"
    end
    local f = io.open("/etc/os-release", "r")
    if f then
      local data = f:read("*a")
      f:close()
      local pretty = data and data:match('PRETTY_NAME="([^"]+)"')
      if pretty and pretty ~= "" then
        return pretty
      end
    end
  elseif sys == "Darwin" then
    return "macOS"
  elseif sys:match("Windows") or sys == "Windows_NT" then
    return "Windows"
  end

  if uname.release and uname.release ~= "" then
    return sys .. " " .. uname.release
  end
  return sys
end

local function keymap_count()
  local n = 0
  for _, mode in ipairs({ "n", "i", "x", "s", "o", "c", "t" }) do
    local ok, maps = pcall(vim.api.nvim_get_keymap, mode)
    if ok and type(maps) == "table" then
      n = n + #maps
    end
    local okb, bmaps = pcall(vim.api.nvim_buf_get_keymap, 0, mode)
    if okb and type(bmaps) == "table" then
      n = n + #bmaps
    end
  end
  return n
end

local function collect()
  local plugins, stats = plugin_info()

  local rows = {
    { "nvim",       nvim_version() },
    { "config",     tilde(vim.fn.stdpath("config")) },
    { "plugins",    plugins },
    { "colors",     colorscheme() },
    { "lsp",        lsp_clients() },
    { "treesitter", ts_parsers() .. " parsers" },
  }

  if stats and type(stats.startuptime) == "number" and stats.startuptime > 0 then
    table.insert(rows, { "startup",  string.format("%.1f ms", stats.startuptime) })
  end
  table.insert(rows, { "lua",     lua_modules() .. " modules" })
  table.insert(rows, { "os",      os_name() })
  table.insert(rows, { "keymaps", tostring(keymap_count()) })
  return rows
end

local function close()
  if win and vim.api.nvim_win_is_valid(win) then
    vim.api.nvim_win_close(win, true)
  end
  win, buf = nil, nil
end

function M.show()
  if win and vim.api.nvim_win_is_valid(win) then
    close()
    return
  end

  hl_setup()

  local title = user_host()
  local rows = collect()
  local key_w = 0
  for _, r in ipairs(rows) do
    key_w = math.max(key_w, vim.fn.strdisplaywidth(r[1]))
  end

  local info = { title, string.rep("-", #title) }
  for _, r in ipairs(rows) do
    local pad = string.rep(" ", key_w - vim.fn.strdisplaywidth(r[1]))
    table.insert(info, r[1] .. pad .. "  " .. r[2])
  end

  local logo_w = 0
  for _, line in ipairs(LOGO) do
    logo_w = math.max(logo_w, vim.fn.strdisplaywidth(line))
  end

  local height = math.max(#LOGO, #info)
  local logo_top = math.floor((height - #LOGO) / 2)
  local info_top = math.floor((height - #info) / 2)
  local gap = "   "

  local lines = {}
  local marks = {} -- {row, col, end_col, hl}  (0-indexed row, byte cols)

  for i = 1, height do
    local lidx = i - logo_top
    local iidx = i - info_top
    local left = (lidx >= 1 and lidx <= #LOGO) and LOGO[lidx] or ""
    local left_pad = left .. string.rep(" ", logo_w - vim.fn.strdisplaywidth(left))
    local right = (iidx >= 1 and iidx <= #info) and info[iidx] or ""
    local line = " " .. left_pad .. gap .. right .. " "
    table.insert(lines, line)

    local row = i - 1
    local left_col = 1
    if lidx >= 1 and lidx <= #LOGO then
      table.insert(marks, { row, left_col, left_col + #LOGO[lidx], "FetchLogo" })
    end
    if iidx >= 1 and iidx <= #info then
      local right_col = 1 + #left_pad + #gap
      if iidx == 1 then
        table.insert(marks, { row, right_col, right_col + #title, "FetchTitle" })
      elseif iidx == 2 then
        table.insert(marks, { row, right_col, right_col + #title, "FetchSep" })
      else
        local key = rows[iidx - 2][1]
        local val = rows[iidx - 2][2]
        local key_end = right_col + #key
        table.insert(marks, { row, right_col, key_end, "FetchKey" })
        local val_col = right_col + key_w + 2
        table.insert(marks, { row, val_col, val_col + #val, "FetchValue" })
      end
    end
  end

  buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local ns = vim.api.nvim_create_namespace("fetch")
  for _, m in ipairs(marks) do
    vim.api.nvim_buf_add_highlight(buf, ns, m[4], m[1], m[2], m[3])
  end

  local width = 0
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end

  local ui = vim.api.nvim_list_uis()[1] or { width = width + 4, height = height + 4 }
  local w = math.min(width, math.max(20, ui.width - 4))
  local h = math.min(height, math.max(5, ui.height - 4))

  win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = w,
    height = h,
    row = math.floor((ui.height - h) / 2),
    col = math.floor((ui.width - w) / 2),
    style = "minimal",
    border = "rounded",
    title = " fetch ",
    title_pos = "center",
    noautocmd = true,
  })

  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].buflisted = false
  vim.bo[buf].filetype = "fetch"
  vim.wo[win].winhighlight = "Normal:FetchNormal,FloatBorder:FetchBorder,FloatTitle:FetchTitle"
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].cursorline = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].wrap = false

  local opts = { buffer = buf, nowait = true, silent = true, desc = "Close fetch" }
  vim.keymap.set("n", "q", close, opts)
  vim.keymap.set("n", "<Esc>", close, opts)
  vim.api.nvim_create_autocmd({ "BufWipeout", "BufLeave" }, {
    buffer = buf,
    once = true,
    callback = close,
  })
end

function M.setup()
  vim.api.nvim_create_user_command("Fetch", M.show, { desc = "Show Neovim sysinfo" })
end

M.setup()

return M
