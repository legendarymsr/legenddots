-- :Nwc — NWC (Neovim Wayland Compositor): Neovim as the brain of a tiny Wayland compositor (nwc/nwc.c, wlroots)
--
-- The Wayland sibling of nx11wm.lua. :Nwc start runs the compositor as a job and
-- opens foot with Neovim inside it; from then on Neovim sends one-line
-- commands over a Unix socket (focus next, close, exec foot, ...) and the C
-- side only draws. Inside the compositor $NWC_SOCK is set, so the Neovim in
-- foot (or any other) controls it with no setup. A few Alt keys are caught by
-- the compositor itself and work in any window (header of nwc/nwc.c).
--
-- Only loaded on :Nwc (init.lua defines a stub), so it costs nothing and
-- can't break Neovim when there's no compositor.

local M = {}

-- Defaults; override with require("nwc").setup({ ... }) before :Nwc start.
M.config = {
  -- foot's csd=none: no titlebars, nwc has no decorations to offer
  terminal = nil,        -- nil = $NWC_TERMINAL or "foot -o csd.preferred=none"
  launcher = nil,        -- nil = $NWC_LAUNCHER or fuzzel/wofi/tofi-drun/bemenu-run if installed
  startup = nil,         -- first window; nil = a terminal running nvim
  sock = nil,            -- nil = $XDG_RUNTIME_DIR/nwc.sock
  scale = nil,           -- nil = $NWC_SCALE; output scale (e.g. 2 or 2.5)
}

local job, errs, sock

local function notify(msg, lvl)
  vim.schedule(function() vim.notify("nwc: " .. msg, lvl or vim.log.levels.INFO) end)
end

-- the compositor: $PATH first, else the one built in the repo (make -C nwc)
local function binary()
  local bin = vim.fn.exepath("nwc")
  if bin ~= "" then return bin end
  local here = vim.fn.resolve(debug.getinfo(1, "S").source:sub(2))
  bin = vim.fn.fnamemodify(here, ":h:h") .. "/nwc/nwc"
  return vim.fn.executable(bin) == 1 and bin or nil
end

local function terminal()
  return M.config.terminal or os.getenv("NWC_TERMINAL") or "foot -o csd.preferred=none"
end

local function launcher()
  if M.config.launcher then return M.config.launcher end
  local env = os.getenv("NWC_LAUNCHER")
  if env and env ~= "" then return env end
  for _, l in ipairs({ "fuzzel", "wofi --show drun", "tofi-drun", "bemenu-run" }) do
    if vim.fn.executable(l:match("%S+")) == 1 then return l end
  end
end

-- ── socket ───────────────────────────────────────────────────────────────────

local function sock_path()
  local env = os.getenv("NWC_SOCK")
  return sock or (env ~= "" and env or nil)
end

-- M.send("focus next"): one command, one connection
function M.send(cmd)
  local path = sock_path()
  if not path then return notify("not running — :Nwc start", vim.log.levels.WARN) end
  local pipe = vim.uv.new_pipe(false)
  pipe:connect(path, function(err)
    if err then
      pipe:close()
      return notify("can't reach " .. path .. " (" .. err .. ")", vim.log.levels.ERROR)
    end
    pipe:write(cmd .. "\n", function()
      pipe:shutdown(function() pipe:close() end)
    end)
  end)
end

-- ── start / stop ─────────────────────────────────────────────────────────────

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
end

function M.start(startup)
  if job or sock_path() then return notify("already running") end
  local bin = binary()
  if not bin then
    return notify("nwc not built — make -C ~/legenddots/nwc (see README)", vim.log.levels.ERROR)
  end
  local rt = os.getenv("XDG_RUNTIME_DIR") or os.getenv("TMPDIR") or "/tmp"
  sock = M.config.sock or (rt .. "/nwc.sock")
  if startup == nil or startup == "" then
    startup = M.config.startup or (terminal() .. " nvim")
  end
  errs = {}
  -- the compositor's own Alt+Return / Alt+d use these
  local env = { XDG_RUNTIME_DIR = rt, NWC_SOCK = sock, NWC_TERMINAL = terminal(), NWC_LAUNCHER = launcher() }
  local scale = M.config.scale or os.getenv("NWC_SCALE")
  if scale and scale ~= "" then env.NWC_SCALE = tostring(scale) end
  job = vim.fn.jobstart({ bin, "-s", startup }, {
    env = env,
    on_stderr = function(_, data)
      for _, l in ipairs(data) do
        if l ~= "" then errs[#errs + 1] = l end
      end
    end,
    on_exit = function(_, code)
      job, sock = nil, nil
      if code ~= 0 then
        notify("exited " .. code .. ": " .. (errs[#errs] or ""), vim.log.levels.ERROR)
      else
        notify("stopped")
      end
    end,
  })
  if job <= 0 then
    job, sock = nil, nil
    return notify("can't run " .. bin, vim.log.levels.ERROR)
  end
  notify("started on " .. sock .. " — on the phone, open the Termux:X11 app before :Nwc start so the screen size is right. Alt+j/k/f/d/Return work in any window")
end

function M.stop()
  if not sock_path() then return notify("not running") end
  M.send("quit")
end

function M.status()
  local path = sock_path()
  if not path then return print("nwc: not running") end
  print(("nwc: running, socket %s%s"):format(path, job and "  (started from this Neovim)" or ""))
end

-- :Nwc <sub> [arg]
local SUB = {
  start = M.start, stop = M.stop, status = M.status,
  next = function() M.send("focus next") end,
  prev = function() M.send("focus prev") end,
  close = function() M.send("close") end,
  full = function() M.send("fullscreen") end,
  term = function() M.send("exec " .. terminal()) end,
  launcher = function()
    local l = launcher()
    if not l then return notify("no launcher — pkg install fuzzel (or set $NWC_LAUNCHER)", vim.log.levels.WARN) end
    M.send("exec " .. l)
  end,
  spawn = function(c)
    if c == "" then return notify("spawn what?", vim.log.levels.WARN) end
    M.send("exec " .. c)
  end,
  scale = function(c)
    local n = tonumber(c)
    if not n or n < 1 then return notify("scale needs a number >= 1 (e.g. 2 or 2.5)", vim.log.levels.WARN) end
    M.send("scale " .. n)
  end,
}
M.subcommands = vim.tbl_keys(SUB)
table.sort(M.subcommands)

function M.cmd(args)
  local sub = args[1] or "start"
  local f = SUB[sub]
  if not f then return notify("unknown subcommand " .. sub, vim.log.levels.WARN) end
  f(table.concat(args, " ", 2))
end

return M
