-- launcher.lua: dmenu_run-style $PATH launcher on Telescope (Neovim, NX11WM, NWC)
local M, uv = {}, vim.uv or vim.loop

function M.executables()
  local seen, out = {}, {}
  for dir in (vim.env.PATH or ""):gmatch("[^:]+") do
    for name, kind in vim.fs.dir(dir) do
      if not seen[name] and kind ~= "directory" and vim.fn.executable(dir .. "/" .. name) == 1 then
        seen[name] = true
        out[#out + 1] = name
      end
    end
  end
  table.sort(out)
  return out
end

local function hold(cmd)
  return cmd .. "; printf '\\n[%s exited %d, Enter to close] ' " .. vim.fn.shellescape(cmd) .. " $?; read -r _"
end
M.hold = hold

-- GUI app? Links a display library, or has a non-terminal .desktop entry. Only run on the picked command.
local GUI_SH = [=[case $1 in sh|bash|dash|zsh|env) exit 1;; esac # .desktop wrappers use these
p=$(command -v "$1") || exit 1
{ readelf -d "$p" || llvm-readelf -d "$p" || ldd "$p"; } 2>/dev/null | grep -qiE 'lib(wayland-client|x11|xcb|gtk|qt[0-9]|sdl)' && exit 0
for d in "${XDG_DATA_HOME:-$HOME/.local/share}/applications" "${PREFIX:-/usr}/share/applications" /usr/share/applications; do
  for f in $(grep -lE "^Exec=([^ ]*/)?$1([[:space:]]|\$)" "$d"/*.desktop 2>/dev/null); do grep -q '^Terminal=true' "$f" || exit 0; done
done
exit 1]=]
function M.is_gui(cmd)
  local bin = cmd:match("^%S+")
  if not bin then return false end
  vim.fn.system({ "sh", "-c", GUI_SH, "sh", bin })
  return vim.v.shell_error == 0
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
  vim.list_extend(list, { "alacritty", "kitty", "wezterm", "xterm" })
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
  if kind == "desktop" then return vim.fn.jobstart(argv, { detach = true }) end
  if argv then
    local out = vim.fn.system(argv)
    if vim.v.shell_error == 0 and not out:find("Error") then return end
    vim.notify("launcher: set 'allow-external-apps = true' in ~/.termux/termux.properties; using a tab", vim.log.levels.WARN)
  end
  vim.cmd("tabnew")
  vim.fn.jobstart({ vim.o.shell, "-c", hold(cmd) }, { term = true })
  vim.cmd("startinsert")
end

local function tokyonight()
  local bg, fg, blue = "#1a1b26", "#c0caf5", "#7aa2f7"
  for _, g in ipairs({ "", "Prompt", "Results" }) do
    vim.api.nvim_set_hl(0, "Telescope" .. g .. "Normal", { fg = fg, bg = bg })
    vim.api.nvim_set_hl(0, "Telescope" .. g .. "Border", { fg = blue, bg = bg })
    vim.api.nvim_set_hl(0, "Telescope" .. g .. "Title", { fg = blue, bg = bg, bold = true })
  end
  for k, v in pairs({ PromptPrefix = { fg = "#bb9af7", bg = bg, bold = true }, PromptCounter = { fg = "#565f89", bg = bg },
    Selection = { fg = fg, bg = "#292e42", bold = true }, SelectionCaret = { fg = blue, bg = "#292e42" },
    Matching = { fg = "#9ece6a", bold = true } }) do vim.api.nvim_set_hl(0, "Telescope" .. k, v) end
end

function M.open(opts)
  tokyonight()
  opts = opts or {}
  local actions, state = require("telescope.actions"), require("telescope.actions.state")
  local on_select = opts.on_select or function(e) M.launch_tui(e.cmd) end
  require("telescope.pickers").new(require("telescope.themes").get_dropdown({ previewer = false, layout_config = opts.layout_config }), {
    prompt_title = opts.title or "Launcher",
    finder = require("telescope.finders").new_table({ results = M.executables() }),
    sorter = require("telescope.config").values.generic_sorter({}),
    attach_mappings = function(buf)
      actions.select_default:replace(function()
        local q, sel = vim.trim(state.get_current_line()), state.get_selected_entry()
        actions.close(buf)
        local typed = q:find(" ") or not sel
        local cmd = typed and q or sel[1]
        if cmd ~= "" then on_select({ name = cmd, cmd = cmd, terminal = not M.is_gui(cmd) }) end
      end)
      return true
    end,
  }):find()
end

function M.open_tui(cmd)
  if cmd and vim.trim(cmd) ~= "" then return M.launch_tui(cmd) end
  M.open()
end

return M
