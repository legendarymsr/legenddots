-- gdbdap.lua — one-key gdb launch for C, C++ and Rust
--
-- F5 / :DapBuild compiles the current file (if it's newer than the binary),
-- asks for args once per file, then starts gdb with cwd set to the file's
-- directory. A later F5 in the same session continues; after the program
-- exits the UI stays open so the console output is still visible.

local M = {}

local args_cache = {} -- [src] = "string of args"
local args_asked = {} -- [src] = true once we've prompted this session

local function split_args(s)
  if not s or s == "" then
    return {}
  end
  return vim.split(s, "%s+", { trimempty = true })
end

local function first_exe(cands)
  for _, c in ipairs(cands) do
    if vim.fn.executable(c) == 1 then
      return c
    end
  end
end

local function compile_cmd(src, out, ft)
  if ft == "c" then
    local cc = first_exe({ "cc", "gcc", "clang" })
    if not cc then return nil, "no C compiler (cc/gcc/clang) in PATH" end
    return { cc, "-g", "-O0", "-o", out, src }
  end
  if ft == "cpp" or ft == "cc" or ft == "cxx" then
    local cxx = first_exe({ "c++", "g++", "clang++" })
    if cxx then
      return { cxx, "-g", "-O0", "-o", out, src }
    end
    if first_exe({ "cc" }) then
      return { "cc", "-x", "c++", "-g", "-O0", "-o", out, src }
    end
    return nil, "no C++ compiler (c++/g++/clang++) in PATH"
  end
  if ft == "rust" then
    local rustc = first_exe({ "rustc" })
    if not rustc then return nil, "no rustc in PATH" end
    return { rustc, "-g", "-o", out, src }
  end
  return nil, "F5 builds and debugs the current C, C++ or Rust file"
end

local function newer_than(src, out)
  local stat = (vim.uv or vim.loop).fs_stat
  local s, o = stat(src), stat(out)
  if not o then
    return true
  end
  if not s then
    return false
  end
  if s.mtime.sec ~= o.mtime.sec then
    return s.mtime.sec > o.mtime.sec
  end
  return (s.mtime.nsec or 0) > (o.mtime.nsec or 0)
end

local function to_qflist(cmd, text)
  local lines = vim.split(text or "", "\n", { trimempty = true })
  vim.fn.setqflist({}, " ", {
    title = table.concat(cmd, " "),
    lines = lines,
    efm = "%f:%l:%c: %t%*[^:]: %m,%f:%l: %t%*[^:]: %m,%m",
  })
  vim.cmd("copen")
end

-- Compile src -> out if the source is newer. Returns true on success.
local function compile(src, out, cmd)
  if vim.bo.modified then
    vim.cmd("update")
  end
  if not newer_than(src, out) then
    return true
  end
  local r = vim.system(cmd, { text = true }):wait()
  if r.code ~= 0 then
    local text = ((r.stderr or "") .. (r.stdout or ""))
    if text == "" then
      text = "compile failed (" .. table.concat(cmd, " ") .. ")"
    end
    to_qflist(cmd, text)
    return false
  end
  pcall(vim.cmd, "cclose")
  return true
end

local function has_breakpoints()
  local ok, bps = pcall(function()
    return require("dap.breakpoints").get()
  end)
  if not ok or not bps then
    return false
  end
  for _, list in pairs(bps) do
    if list and #list > 0 then
      return true
    end
  end
  return false
end

local function is_narrow()
  return vim.o.columns < 80
end

local last_narrow

function M.setup_ui(opts)
  opts = opts or {}
  local narrow = is_narrow()
  if not opts.force and last_narrow == narrow then
    return
  end
  last_narrow = narrow
  require("dapui").setup({
    controls = { enabled = not narrow },
    expand_lines = not narrow,
    layouts = narrow and {
      -- Termux portrait (~45 columns): no sidebar, just a bottom tray.
      -- Use the REPL (not the empty integrated-terminal "console"):
      -- gdb DAP writes program stdout there via output events.
      {
        elements = {
          { id = "scopes", size = 0.42 },
          { id = "repl", size = 0.58 },
        },
        size = 14,
        position = "bottom",
      },
    } or {
      {
        elements = {
          { id = "scopes", size = 0.35 },
          { id = "watches", size = 0.20 },
          { id = "stacks", size = 0.25 },
          { id = "breakpoints", size = 0.20 },
        },
        size = 36,
        position = "left",
      },
      {
        elements = {
          { id = "repl", size = 0.35 },
          { id = "console", size = 0.65 },
        },
        size = 10,
        position = "bottom",
      },
    },
  })
end

local function open_ui()
  M.setup_ui()
  require("dapui").open()
end

local function close_ui()
  pcall(function() require("dapui").close() end)
end

local function launch_gdb(src, out, args)
  if vim.fn.executable("gdb") == 0 then
    vim.notify("gdb not found in PATH (need gdb 14+ for DAP mode)", vim.log.levels.ERROR)
    return
  end
  close_ui()
  open_ui()
  require("dap").run({
    name = "Launch",
    type = "gdb",
    request = "launch",
    program = out,
    args = args or {},
    cwd = vim.fn.fnamemodify(src, ":h"),
    stopAtBeginningOfMainSubprogram = not has_breakpoints(),
  })
end

-- Build (if needed) and start gdb on the current file. `force_ask` re-prompts args.
function M.launch(opts)
  opts = opts or {}
  local src = vim.fn.expand("%:p")
  if src == "" or vim.fn.filereadable(src) == 0 then
    vim.notify("No file to compile", vim.log.levels.ERROR)
    return
  end
  local ft = vim.bo.filetype
  local out = vim.fn.expand("%:p:r")
  local cmd, err = compile_cmd(src, out, ft)
  if not cmd then
    vim.notify(err, vim.log.levels.WARN)
    return
  end
  if not compile(src, out, cmd) then
    return
  end

  local function go(value)
    if value == nil then
      return -- cancelled
    end
    args_cache[src] = value
    args_asked[src] = true
    launch_gdb(src, out, split_args(value))
  end

  if not opts.force_ask and args_asked[src] then
    go(args_cache[src] or "")
    return
  end
  vim.ui.input({
    prompt = "Args: ",
    default = args_cache[src] or "",
  }, go)
end

-- gdb's "stopped" event can arrive before nvim-dap has assigned
-- stopped_thread_id. Pressing F5 in that window would pop nvim-dap's
-- "Not focused on any stopped Thread" menu instead of continuing.
local function focus_stopped(session)
  if not session then
    return false
  end
  if session.stopped_thread_id then
    return true
  end
  if session.threads then
    for _, t in pairs(session.threads) do
      if t.stopped and t.id then
        session.stopped_thread_id = t.id
        return true
      end
    end
  end
  return false
end

function M.f5()
  local dap = require("dap")
  local session = dap.session()
  if session then
    if focus_stopped(session) then
      dap.continue()
    end
    return
  end
  M.launch()
end

function M.edit_args()
  local src = vim.fn.expand("%:p")
  if src == "" then
    vim.notify("No file to set args for", vim.log.levels.WARN)
    return
  end
  vim.ui.input({
    prompt = "Args: ",
    default = args_cache[src] or "",
  }, function(value)
    if value == nil then
      return
    end
    args_cache[src] = value
    args_asked[src] = true
    vim.notify("Debug args: " .. (value == "" and "(none)" or value))
  end)
end

function M.terminate()
  local dap = require("dap")
  if dap.session() then
    dap.terminate()
  end
  close_ui()
end

function M.pick()
  local items = { "Attach to process", "Launch other program" }
  vim.ui.select(items, { prompt = "Debug" }, function(choice)
    if not choice then
      return
    end
    local dap = require("dap")
    if choice == "Attach to process" then
      open_ui()
      dap.run({
        name = "Attach to process",
        type = "gdb",
        request = "attach",
        pid = require("dap.utils").pick_process,
        cwd = "${workspaceFolder}",
      })
      return
    end
    vim.ui.input({
      prompt = "Path to executable: ",
      default = vim.fn.getcwd() .. "/",
      completion = "file",
    }, function(path)
      if not path or path == "" then
        return
      end
      vim.ui.input({
        prompt = "Args: ",
        default = "",
      }, function(value)
        if value == nil then
          return
        end
        open_ui()
        dap.run({
          name = "Launch other program",
          type = "gdb",
          request = "launch",
          program = path,
          args = split_args(value),
          cwd = vim.fn.fnamemodify(path, ":h"),
          stopAtBeginningOfMainSubprogram = not has_breakpoints(),
        })
      end)
    end)
  end)
end

function M.setup()
  local dap = require("dap")
  require("nvim-dap-virtual-text").setup({ virt_text_pos = "eol" })
  M.setup_ui()

  -- Open on start; stay open when the program exits so the console remains.
  -- Close happens in M.terminate() (<leader>dt) or on the next launch.
  dap.listeners.before.attach.dapui_config = function() open_ui() end
  dap.listeners.before.launch.dapui_config = function() open_ui() end
  dap.listeners.after.event_stopped.gdbdap_focus = function(session, body)
    if not session or session.stopped_thread_id then
      return
    end
    if body and body.threadId then
      session.stopped_thread_id = body.threadId
      return
    end
    focus_stopped(session)
  end

  -- Tokyo Night signs (re-applied after :colorscheme)
  local function style()
    vim.api.nvim_set_hl(0, "DapBreakpoint",          { fg = "#f7768e" })
    vim.api.nvim_set_hl(0, "DapBreakpointCondition", { fg = "#ff9e64" })
    vim.api.nvim_set_hl(0, "DapBreakpointRejected",  { fg = "#565f89" })
    vim.api.nvim_set_hl(0, "DapLogPoint",            { fg = "#7dcfff" })
    vim.api.nvim_set_hl(0, "DapStopped",             { fg = "#e0af68", bold = true })
    vim.api.nvim_set_hl(0, "DapStoppedLine",         { bg = "#292e42" })
    local signs = {
      { "DapBreakpoint",          "●", "DapBreakpoint" },
      { "DapBreakpointCondition", "◐", "DapBreakpointCondition" },
      { "DapBreakpointRejected",  "○", "DapBreakpointRejected" },
      { "DapLogPoint",            "◆", "DapLogPoint" },
      { "DapStopped",             "▶", "DapStopped", "DapStoppedLine" },
    }
    for _, s in ipairs(signs) do
      vim.fn.sign_define(s[1], { text = s[2], texthl = s[3], linehl = s[4] or "", numhl = s[3] })
    end
  end
  style()
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = vim.api.nvim_create_augroup("DapTokyoNight", { clear = true }),
    callback = style,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = vim.api.nvim_create_augroup("DapNarrowLayout", { clear = true }),
    callback = function()
      if last_narrow ~= is_narrow() then
        M.setup_ui()
        if require("dap").session() or vim.fn.bufexists("DAP Scopes") == 1 then
          pcall(function() require("dapui").open() end)
        end
      end
    end,
  })

  dap.adapters.gdb = function(cb)
    if vim.fn.executable("gdb") == 0 then
      vim.notify("gdb not found in PATH (need gdb 14+ for DAP mode)", vim.log.levels.ERROR)
      return
    end
    cb({ type = "executable", command = "gdb", args = { "-i", "dap" } })
  end

  -- Kept for <leader>dl / dap.continue() pickers, not used by F5.
  dap.configurations.c = {
    {
      name = "Attach to process",
      type = "gdb",
      request = "attach",
      pid = require("dap.utils").pick_process,
      cwd = "${workspaceFolder}",
    },
    {
      name = "Launch other program",
      type = "gdb",
      request = "launch",
      program = function()
        return coroutine.create(function(co)
          vim.ui.input({
            prompt = "Path to executable: ",
            default = vim.fn.getcwd() .. "/",
            completion = "file",
          }, function(value)
            coroutine.resume(co, (value and value ~= "") and value or dap.ABORT)
          end)
        end)
      end,
      args = function()
        return coroutine.create(function(co)
          vim.ui.input({ prompt = "Args: ", default = "" }, function(value)
            if value == nil then
              coroutine.resume(co, dap.ABORT)
            else
              coroutine.resume(co, split_args(value))
            end
          end)
        end)
      end,
      cwd = "${workspaceFolder}",
      stopAtBeginningOfMainSubprogram = true,
    },
  }
  dap.configurations.cpp = dap.configurations.c
  dap.configurations.rust = dap.configurations.c

  vim.api.nvim_create_user_command("DapBuild", function()
    M.launch()
  end, { desc = "Compile the current file if needed and start gdb" })

  pcall(function()
    require("which-key").add({ { "<leader>d", group = "Debug", mode = { "n", "v" } } })
  end)
end

-- Exposed for tests.
M._args_cache = args_cache
M._args_asked = args_asked
M._split_args = split_args

return M
