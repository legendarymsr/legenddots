-- :Nx11wm — NX11WM (Neovim X11 Window Manager): Neovim as an X11 tiling window manager (LuaJIT FFI → Xlib)
--
-- Neovim runs in a terminal window (st/xterm/aterm); :Nx11wm start makes this
-- Neovim the window manager of $DISPLAY. Master-stack tiling, click/keys to
-- focus, 9 workspaces, Tokyo Night borders. Global keys are grabbed on the
-- root window, so they work no matter which window has focus.
--
-- Only loaded on :Nx11wm (init.lua defines a stub), so it costs nothing and
-- can't break Neovim when there's no X server.

local ffi = require("ffi")
local bit = require("bit")
local band, bor, bnot = bit.band, bit.bor, bit.bnot

-- Xlib calls our error handler (a LuaJIT callback) from inside XSync/XPending.
-- Callbacks into Lua aren't allowed from JIT-compiled code, so keep this
-- module interpreted; it only runs on X events, speed is irrelevant.
jit.off(true, true)

ffi.cdef([[
typedef unsigned long XID;
typedef XID Window;
typedef XID Atom;
typedef XID KeySym;
typedef XID Cursor;
typedef unsigned long Time;
typedef unsigned char KeyCode;
typedef int Bool;
typedef int Status;
typedef struct _XDisplay Display;

typedef struct { int type; unsigned long serial; Bool send_event; Display *display; Window window; } XAnyEvent;
typedef struct { int type; unsigned long serial; Bool send_event; Display *display; Window window, root, subwindow;
  Time time; int x, y, x_root, y_root; unsigned int state; unsigned int keycode; Bool same_screen; } XKeyEvent;
typedef struct { int type; unsigned long serial; Bool send_event; Display *display; Window window, root, subwindow;
  Time time; int x, y, x_root, y_root; unsigned int state; unsigned int button; Bool same_screen; } XButtonEvent;
typedef struct { int type; unsigned long serial; Bool send_event; Display *display; Window parent; Window window; } XMapRequestEvent;
typedef struct { int type; unsigned long serial; Bool send_event; Display *display; Window parent; Window window;
  int x, y, width, height, border_width; Window above; int detail; unsigned long value_mask; } XConfigureRequestEvent;
typedef struct { int type; unsigned long serial; Bool send_event; Display *display; Window event; Window window;
  int x, y, width, height, border_width; Window above; Bool override_redirect; } XConfigureEvent;
typedef struct { int type; unsigned long serial; Bool send_event; Display *display; Window event; Window window; } XDestroyWindowEvent;
typedef struct { int type; unsigned long serial; Bool send_event; Display *display; Window event; Window window; Bool from_configure; } XUnmapEvent;
typedef struct { int type; unsigned long serial; Bool send_event; Display *display; Window window;
  Atom message_type; int format; union { char b[20]; short s[10]; long l[5]; } data; } XClientMessageEvent;
typedef union {
  int type; XAnyEvent xany; XKeyEvent xkey; XButtonEvent xbutton; XMapRequestEvent xmaprequest;
  XConfigureRequestEvent xconfigurerequest; XConfigureEvent xconfigure; XDestroyWindowEvent xdestroywindow;
  XUnmapEvent xunmap; XClientMessageEvent xclient; long pad[24];
} XEvent;
typedef struct { int type; Display *display; XID resourceid; unsigned long serial;
  unsigned char error_code, request_code, minor_code; } XErrorEvent;
typedef int (*XErrorHandler)(Display *, XErrorEvent *);
typedef struct { int x, y, width, height, border_width; Window sibling; int stack_mode; } XWindowChanges;
typedef struct { int x, y, width, height, border_width, depth; void *visual; Window root; int class;
  int bit_gravity, win_gravity, backing_store; unsigned long backing_planes, backing_pixel; Bool save_under;
  XID colormap; Bool map_installed; int map_state; long all_event_masks, your_event_mask, do_not_propagate_mask;
  Bool override_redirect; void *screen; } XWindowAttributes;

Display *XOpenDisplay(const char *);
int XCloseDisplay(Display *);
int XDefaultScreen(Display *);
Window XRootWindow(Display *, int);
int XDisplayWidth(Display *, int);
int XDisplayHeight(Display *, int);
int XConnectionNumber(Display *);
int XPending(Display *);
int XNextEvent(Display *, XEvent *);
int XSelectInput(Display *, Window, long);
int XSync(Display *, Bool);
int XFlush(Display *);
XErrorHandler XSetErrorHandler(XErrorHandler);
int XMapWindow(Display *, Window);
int XMoveResizeWindow(Display *, Window, int, int, unsigned int, unsigned int);
int XMoveWindow(Display *, Window, int, int);
int XConfigureWindow(Display *, Window, unsigned int, XWindowChanges *);
int XSetWindowBorder(Display *, Window, unsigned long);
int XSetWindowBorderWidth(Display *, Window, unsigned int);
int XSetWindowBackground(Display *, Window, unsigned long);
int XClearWindow(Display *, Window);
int XSetInputFocus(Display *, Window, int, Time);
int XRaiseWindow(Display *, Window);
int XKillClient(Display *, XID);
Status XSendEvent(Display *, Window, Bool, long, XEvent *);
Atom XInternAtom(Display *, const char *, Bool);
Status XGetWMProtocols(Display *, Window, Atom **, int *);
int XFree(void *);
int XGrabKey(Display *, int, unsigned int, Window, Bool, int, int);
int XUngrabKey(Display *, int, unsigned int, Window);
KeyCode XKeysymToKeycode(Display *, KeySym);
KeySym XStringToKeysym(const char *);
int XGrabButton(Display *, unsigned int, unsigned int, Window, Bool, unsigned int, int, int, Window, Cursor);
int XUngrabButton(Display *, unsigned int, unsigned int, Window);
int XAllowEvents(Display *, int, Time);
Status XQueryTree(Display *, Window, Window *, Window *, Window **, unsigned int *);
Status XGetWindowAttributes(Display *, Window, XWindowAttributes *);
Status XGetTransientForHint(Display *, Window, Window *);
Status XFetchName(Display *, Window, char **);
Cursor XCreateFontCursor(Display *, unsigned int);
int XDefineCursor(Display *, Window, Cursor);
int XChangeProperty(Display *, Window, Atom, Atom, int, int, const unsigned char *, int);
]])

-- X protocol constants
local KeyPress, ButtonPress = 2, 4
local DestroyNotify, UnmapNotify, MapRequest = 17, 18, 20
local ConfigureNotify, ConfigureRequest, ClientMessage = 22, 23, 33
local ButtonPressMask = 4
local StructureNotifyMask = bit.lshift(1, 17)
local SubstructureNotifyMask = bit.lshift(1, 19)
local SubstructureRedirectMask = bit.lshift(1, 20)
local ShiftMask, LockMask, ControlMask = 1, 2, 4
local MODS = { Mod1 = 8, Mod4 = 64, Alt = 8, Super = 64 }
local NumLockMask = 16 -- Mod2 on practically every keymap
local GrabModeSync, GrabModeAsync = 0, 1
local ReplayPointer = 2
local AnyButton, AnyModifier = 0, bit.lshift(1, 15)
local RevertToPointerRoot = 1
local CWX, CWY, CWWidth, CWHeight, CWBorderWidth, CWSibling, CWStackMode = 1, 2, 4, 8, 16, 32, 64
local BadAccess, BadWindow = 10, 3
local IsViewable = 2
local XA_ATOM, XA_WINDOW, XA_STRING = 4, 33, 31

local M = {}

-- Defaults; override with require("nx11wm").setup({ ... }) before :Nx11wm start.
M.config = {
  mod = "Mod1",          -- Alt. "Mod4" for Super if your keyboard has one.
  border = 2,
  gap = 6,
  mfact = 0.55,          -- master area share
  layout = nil,          -- "tile" | "bstack" | "monocle"; nil = pick by screen shape
  workspaces = 9,
  terminal = nil,        -- nil = $NX11WM_TERMINAL or the first of st/aterm/xterm/...
  launcher = nil,        -- nil = $NX11WM_LAUNCHER or built-in Neovim fuzzy finder (lua/launcher.lua)
  -- st has no runtime config file, so the font goes on its command line
  -- (pkg install ttf-jetbrains-mono) and the colours are sent as escape
  -- codes (see theme_terminal below and the st block in .zshrc).
  st_font = "JetBrains Mono:pixelsize=14:antialias=true:autohint=true",
  -- terminal palette for st; read from here, the same file Termux uses
  palette_file = "~/.termux/colors.properties",
  colors = {             -- Tokyo Night
    focus = 0x7aa2f7,    -- blue
    normal = 0x3b4261,   -- muted
    nvim = 0xbb9af7,     -- purple: the tile Neovim itself lives in (unfocused)
    root = 0x1a1b26,     -- background
  },
}

local LAYOUTS = { "tile", "bstack", "monocle" }

local X           -- the libX11 handle
local S = nil     -- running state; nil when stopped

local function notify(msg, lvl)
  vim.schedule(function() vim.notify("nx11wm: " .. msg, lvl or vim.log.levels.INFO) end)
end

local function load_x11()
  if X then return X end
  local prefix = os.getenv("PREFIX") -- Termux: /data/data/com.termux/files/usr
  local names = { "X11", "libX11.so.6", "libX11.so" }
  if prefix then table.insert(names, 1, prefix .. "/lib/libX11.so") end
  local errs = {}
  for _, n in ipairs(names) do
    local ok, lib = pcall(ffi.load, n)
    if ok then X = lib; return X end
    errs[#errs + 1] = tostring(lib)
  end
  return nil, table.concat(errs, "; ")
end

-- ── clients ───────────────────────────────────────────────────────────────────

local function key(w) return tonumber(w) end

local function find(w)
  w = key(w)
  for i, c in ipairs(S.clients) do
    if c.win == w then return c, i end
  end
end

local function visible()
  local out = {}
  for _, c in ipairs(S.clients) do
    if c.ws == S.ws then out[#out + 1] = c end
  end
  return out
end

local function tiled()
  local out = {}
  for _, c in ipairs(S.clients) do
    if c.ws == S.ws and not c.floating then out[#out + 1] = c end
  end
  return out
end

local function title(w)
  local p = ffi.new("char*[1]")
  if X.XFetchName(S.dpy, w, p) ~= 0 and p[0] ~= nil then
    local s = ffi.string(p[0])
    X.XFree(p[0])
    return s
  end
  return ""
end

local function supports_delete(w)
  local protos, n = ffi.new("Atom*[1]"), ffi.new("int[1]")
  local found = false
  if X.XGetWMProtocols(S.dpy, w, protos, n) ~= 0 then
    for i = 0, n[0] - 1 do
      if protos[0][i] == S.atoms.WM_DELETE_WINDOW then found = true end
    end
    X.XFree(protos[0])
  end
  return found
end

local function grab_buttons(c, focused)
  X.XUngrabButton(S.dpy, AnyButton, AnyModifier, c.win)
  if not focused then
    -- click on an unfocused window: we see it first, focus it, then replay it
    X.XGrabButton(S.dpy, AnyButton, AnyModifier, c.win, 0, ButtonPressMask,
      GrabModeSync, GrabModeSync, 0, 0)
  end
end

local function set_active(w)
  local v = ffi.new("Window[1]", w or 0)
  X.XChangeProperty(S.dpy, S.root, S.atoms._NET_ACTIVE_WINDOW, XA_WINDOW, 32, 0,
    ffi.cast("const unsigned char*", v), w and 1 or 0)
end

local function focus(c)
  local vis = visible()
  if c and c.ws ~= S.ws then c = nil end
  if not c then c = S.sel[S.ws] end
  if c and c.ws ~= S.ws then c = nil end
  if not c then c = vis[1] end
  for _, o in ipairs(vis) do
    local col = (o == c) and S.cfg.colors.focus or (o.nvim and S.cfg.colors.nvim or S.cfg.colors.normal)
    X.XSetWindowBorder(S.dpy, o.win, col)
    grab_buttons(o, o == c)
  end
  S.sel[S.ws] = c
  if c then
    X.XSetInputFocus(S.dpy, c.win, RevertToPointerRoot, 0)
    if c.floating or S.layout == "monocle" then X.XRaiseWindow(S.dpy, c.win) end
    set_active(c.win)
  else
    X.XSetInputFocus(S.dpy, S.root, RevertToPointerRoot, 0)
    set_active(nil)
  end
end

local function place(c, x, y, w, h)
  local b = S.cfg.border
  w, h = math.max(1, w - 2 * b), math.max(1, h - 2 * b)
  c.x, c.y, c.w, c.h = x, y, w, h
  X.XMoveResizeWindow(S.dpy, c.win, x, y, w, h)
end

-- Lay out the current workspace; park every other workspace off-screen.
local function arrange()
  local W, H, g = S.sw, S.sh, S.cfg.gap
  for _, c in ipairs(S.clients) do
    if c.ws ~= S.ws then X.XMoveWindow(S.dpy, c.win, -2 * W, 0) end
  end
  local t = tiled()
  local n = #t
  -- usable area, inset by half a gap; each cell is inset by another half gap
  local ax, ay, aw, ah = g / 2, g / 2, W - g, H - g
  local function cell(c, x, y, w, h)
    place(c, math.floor(x + g / 2), math.floor(y + g / 2), math.floor(w - g), math.floor(h - g))
  end
  if n == 1 or (n > 0 and S.layout == "monocle") then
    for _, c in ipairs(t) do cell(c, ax, ay, aw, ah) end
  elseif n > 1 and S.layout == "tile" then
    local mw = math.floor(aw * S.mfact)
    cell(t[1], ax, ay, mw, ah)
    local sh = ah / (n - 1)
    for i = 2, n do cell(t[i], ax + mw, ay + (i - 2) * sh, aw - mw, sh) end
  elseif n > 1 then -- bstack: master on top, stack side by side below (phones held upright)
    local mh = math.floor(ah * S.mfact)
    cell(t[1], ax, ay, aw, mh)
    local sw = aw / (n - 1)
    for i = 2, n do cell(t[i], ax + (i - 2) * sw, ay + mh, sw, ah - mh) end
  end
  for _, c in ipairs(S.clients) do
    if c.ws == S.ws and c.floating then
      X.XMoveResizeWindow(S.dpy, c.win, c.x, c.y, c.w, c.h)
      X.XRaiseWindow(S.dpy, c.win)
    end
  end
  focus(S.sel[S.ws])
  X.XFlush(S.dpy)
end

local function toplevel(w)
  -- xterm's $WINDOWID is its VT100 widget, a child of the real top-level window
  local root, parent = ffi.new("Window[1]"), ffi.new("Window[1]")
  local kids, nk = ffi.new("Window*[1]"), ffi.new("unsigned int[1]")
  for _ = 1, 8 do
    if X.XQueryTree(S.dpy, w, root, parent, kids, nk) == 0 then return w end
    if kids[0] ~= nil then X.XFree(kids[0]) end
    if parent[0] == root[0] or parent[0] == 0 then return w end
    w = parent[0]
  end
  return w
end

local function manage(w, wa)
  w = key(w)
  if find(w) then return end
  local c = { win = w, ws = S.ws, name = title(w) }
  c.nvim = (w == S.nvim_win)
  local tr = ffi.new("Window[1]")
  if X.XGetTransientForHint(S.dpy, w, tr) ~= 0 and tr[0] ~= 0 then
    -- dialogs float, centred, at the size they asked for
    c.floating = true
    local b = S.cfg.border
    c.w, c.h = math.min(wa.width, S.sw - 2 * b), math.min(wa.height, S.sh - 2 * b)
    c.x, c.y = math.floor((S.sw - c.w) / 2) - b, math.floor((S.sh - c.h) / 2) - b
    local parent = find(tr[0])
    if parent then c.ws = parent.ws end
  end
  X.XSetWindowBorderWidth(S.dpy, w, S.cfg.border)
  X.XSetWindowBorder(S.dpy, w, S.cfg.colors.normal)
  if c.nvim then
    table.insert(S.clients, 1, c) -- Neovim's terminal starts as master
  else
    table.insert(S.clients, c)
  end
  X.XMapWindow(S.dpy, w)
  S.sel[c.ws] = c
  arrange()
end

local function unmanage(w)
  local c, i = find(w)
  if not c then return end
  table.remove(S.clients, i)
  for ws, sc in pairs(S.sel) do
    if sc == c then S.sel[ws] = nil end
  end
  arrange()
end

-- ── actions (bound to keys and :Nx11wm subcommands) ─────────────────────────────

local A = {}

function A.focus_step(d)
  local vis = visible()
  if #vis == 0 then return end
  local cur = 1
  for i, c in ipairs(vis) do if c == S.sel[S.ws] then cur = i end end
  focus(vis[(cur - 1 + d) % #vis + 1])
  X.XFlush(S.dpy)
end
function A.next() A.focus_step(1) end
function A.prev() A.focus_step(-1) end

function A.zoom() -- swap the focused window with the master (or master with next)
  local t = tiled()
  local c = S.sel[S.ws]
  if #t < 2 or not c or c.floating then return end
  local target = (c == t[1]) and t[2] or c
  local _, i = find(target.win)
  local _, m = find(t[1].win)
  S.clients[i], S.clients[m] = S.clients[m], S.clients[i]
  S.sel[S.ws] = target
  arrange()
end

function A.move_step(d) -- move the focused window up/down the stack
  local c = S.sel[S.ws]
  if not c then return end
  local t = tiled()
  for i, o in ipairs(t) do
    if o == c then
      local j = (i - 1 + d) % #t + 1
      local _, a = find(t[i].win)
      local _, b = find(t[j].win)
      S.clients[a], S.clients[b] = S.clients[b], S.clients[a]
      break
    end
  end
  arrange()
end

function A.mfact(d)
  S.mfact = math.max(0.15, math.min(0.85, S.mfact + d))
  arrange()
end

function A.layout(name)
  if name and name ~= "" then
    if not vim.tbl_contains(LAYOUTS, name) then return notify("unknown layout " .. name, vim.log.levels.WARN) end
    S.layout = name
  else
    for i, l in ipairs(LAYOUTS) do
      if l == S.layout then S.layout = LAYOUTS[i % #LAYOUTS + 1]; break end
    end
  end
  arrange()
  notify("layout " .. S.layout)
end

function A.float()
  local c = S.sel[S.ws]
  if not c then return end
  c.floating = not c.floating
  if c.floating then
    local b = S.cfg.border
    c.w, c.h = math.floor(S.sw * 0.6), math.floor(S.sh * 0.6)
    c.x, c.y = math.floor((S.sw - c.w) / 2) - b, math.floor((S.sh - c.h) / 2) - b
  end
  arrange()
end

function A.close()
  local c = S.sel[S.ws]
  if not c then return end
  if supports_delete(c.win) then
    local ev = ffi.new("XEvent")
    ev.xclient.type = ClientMessage
    ev.xclient.window = c.win
    ev.xclient.message_type = S.atoms.WM_PROTOCOLS
    ev.xclient.format = 32
    ev.xclient.data.l[0] = S.atoms.WM_DELETE_WINDOW
    ev.xclient.data.l[1] = 0
    X.XSendEvent(S.dpy, c.win, 0, 0, ev)
  else
    X.XKillClient(S.dpy, c.win)
  end
  X.XFlush(S.dpy)
end

function A.view(n)
  n = tonumber(n)
  if not n or n < 1 or n > S.cfg.workspaces or n == S.ws then return end
  S.ws = n
  arrange()
end

function A.send(n) -- move the focused window to workspace n
  n = tonumber(n)
  local c = S.sel[S.ws]
  if not c or not n or n < 1 or n > S.cfg.workspaces or n == S.ws then return end
  c.ws = n
  S.sel[S.ws] = nil
  S.sel[n] = c
  arrange()
end

function A.nvim() -- jump back to the Neovim tile
  for _, c in ipairs(S.clients) do
    if c.nvim then
      if c.ws ~= S.ws then S.ws = c.ws; arrange() end
      focus(c)
      X.XFlush(S.dpy)
      return
    end
  end
end

local function first_exe(list)
  for _, e in ipairs(list) do
    local bin = e:match("^%S+")
    if vim.fn.executable(bin) == 1 then return e end
  end
end

function A.spawn(cmd)
  if not cmd or cmd == "" then return end
  vim.schedule(function()
    local id = vim.fn.jobstart({ vim.o.shell, "-c", cmd }, { detach = true })
    if id <= 0 then vim.notify("nx11wm: could not run " .. cmd, vim.log.levels.ERROR) end
  end)
end

local function terminal_cmd()
  local t = S.cfg.terminal or os.getenv("NX11WM_TERMINAL")
    or first_exe({ "st", "aterm", "xterm", "alacritty", "kitty", "lxterminal", "xfce4-terminal" })
  if not t then return nil end
  if t == "st" and S.cfg.st_font then t = "st -f " .. vim.fn.shellescape(S.cfg.st_font) end
  return t
end

function A.terminal()
  local t = terminal_cmd()
  if not t then return notify("no X terminal found (pkg install st)", vim.log.levels.WARN) end
  A.spawn(t)
end

function A.launcher()
  local ext = S.cfg.launcher or os.getenv("NX11WM_LAUNCHER")
  if ext and ext ~= "" then return A.spawn(ext) end
  A.nvim()
  vim.schedule(function()
    require("launcher").open({
      mode = "gui",
      title = "NX11WM Launcher",
      on_select = function(entry)
        if entry.terminal then
          local t = terminal_cmd()
          if t then
            return A.spawn(t .. " -e sh -c " .. vim.fn.shellescape(entry.cmd))
          end
        end
        A.spawn(entry.cmd)
      end,
    })
  end)
end

function A.quit() M.stop() end

-- ── st palette ───────────────────────────────────────────────────────────────

-- Tokyo Night, same values as termux/colors.properties (used if that's missing)
local PALETTE = {
  background = "#1a1b26", foreground = "#c0caf5", cursor = "#c0caf5",
  "#15161e", "#f7768e", "#9ece6a", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#a9b1d6",
  "#414868", "#f7768e", "#9ece6a", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#c0caf5",
}

local function palette(file)
  local p = vim.deepcopy(PALETTE)
  local f = file and io.open(vim.fn.expand(file), "r")
  if not f then return p end
  for line in f:lines() do
    local k, v = line:match("^%s*([%w]+)%s*=%s*(#%x+)")
    local n = k and tonumber(k:match("^color(%d+)$"))
    if n and n < 16 then p[n + 1] = v elseif k and p[k] then p[k] = v end
  end
  f:close()
  return p
end

-- Neovim's own st was started before any shell rc ran, so colour it from
-- here: OSC 4 (palette), 10/11/12 (fg/bg/cursor) are what st understands.
-- This is what fills st's border and the gaps around Neovim's grid.
local function theme_terminal(file)
  if not (os.getenv("TERM") or ""):match("^st") or not vim.api.nvim_ui_send then return end
  local p = palette(file)
  local out = {}
  for i = 1, 16 do out[#out + 1] = ("\27]4;%d;%s\7"):format(i - 1, p[i]) end
  out[#out + 1] = ("\27]10;%s\7\27]11;%s\7\27]12;%s\7"):format(p.foreground, p.background, p.cursor)
  pcall(vim.api.nvim_ui_send, table.concat(out))
end

-- ── keys ─────────────────────────────────────────────────────────────────────

local function bindings()
  local b = {
    { "Return", 0, A.zoom },
    { "Return", ShiftMask, A.terminal },
    { "d", 0, A.launcher },
    { "j", 0, A.next },
    { "k", 0, A.prev },
    { "j", ShiftMask, function() A.move_step(1) end },
    { "k", ShiftMask, function() A.move_step(-1) end },
    { "h", 0, function() A.mfact(-0.05) end },
    { "l", 0, function() A.mfact(0.05) end },
    { "space", 0, function() A.layout() end },
    { "f", ShiftMask, A.float },
    { "c", ShiftMask, A.close },
    { "n", 0, A.nvim },
    { "e", ShiftMask, A.quit },
  }
  for i = 1, math.min(9, S.cfg.workspaces) do
    b[#b + 1] = { tostring(i), 0, function() A.view(i) end }
    b[#b + 1] = { tostring(i), ShiftMask, function() A.send(i) end }
  end
  return b
end

local function grab_keys()
  S.keys = {}
  local mod = MODS[S.cfg.mod] or 8
  for _, k in ipairs(bindings()) do
    local code = X.XKeysymToKeycode(S.dpy, X.XStringToKeysym(k[1]))
    if code ~= 0 then
      local m = bor(mod, k[2])
      S.keys[code .. ":" .. m] = k[3]
      -- also grab with CapsLock / NumLock on, or the binding silently dies
      for _, extra in ipairs({ 0, LockMask, NumLockMask, bor(LockMask, NumLockMask) }) do
        X.XGrabKey(S.dpy, code, bor(m, extra), S.root, 1, GrabModeAsync, GrabModeAsync)
      end
    end
  end
end

-- ── events ───────────────────────────────────────────────────────────────────

local handlers = {}

handlers[MapRequest] = function(ev)
  local w = ev.xmaprequest.window
  local wa = ffi.new("XWindowAttributes")
  if X.XGetWindowAttributes(S.dpy, w, wa) == 0 or wa.override_redirect ~= 0 then return end
  manage(w, wa)
end

handlers[ConfigureRequest] = function(ev)
  local e = ev.xconfigurerequest
  local c = find(e.window)
  if c and not c.floating then
    -- tiled: refuse, but tell the client the size it actually has
    local ce = ffi.new("XEvent")
    ce.xconfigure.type = ConfigureNotify
    ce.xconfigure.display = S.dpy
    ce.xconfigure.event = c.win
    ce.xconfigure.window = c.win
    ce.xconfigure.x, ce.xconfigure.y = c.x or 0, c.y or 0
    ce.xconfigure.width, ce.xconfigure.height = c.w or 1, c.h or 1
    ce.xconfigure.border_width = S.cfg.border
    X.XSendEvent(S.dpy, c.win, 0, StructureNotifyMask, ce)
  else
    local wc = ffi.new("XWindowChanges")
    wc.x, wc.y, wc.width, wc.height = e.x, e.y, e.width, e.height
    wc.border_width, wc.sibling, wc.stack_mode = e.border_width, e.above, e.detail
    X.XConfigureWindow(S.dpy, e.window, e.value_mask, wc)
    if c then
      if band(e.value_mask, CWX) ~= 0 then c.x = e.x end
      if band(e.value_mask, CWY) ~= 0 then c.y = e.y end
      if band(e.value_mask, CWWidth) ~= 0 then c.w = e.width end
      if band(e.value_mask, CWHeight) ~= 0 then c.h = e.height end
    end
  end
end

handlers[DestroyNotify] = function(ev) unmanage(ev.xdestroywindow.window) end
handlers[UnmapNotify] = function(ev) unmanage(ev.xunmap.window) end

handlers[ConfigureNotify] = function(ev)
  -- root resized (e.g. Termux:X11 rotated): re-tile for the new shape
  if ev.xconfigure.window == S.root then
    S.sw, S.sh = ev.xconfigure.width, ev.xconfigure.height
    arrange()
  end
end

handlers[KeyPress] = function(ev)
  local st = band(ev.xkey.state, bnot(bor(LockMask, NumLockMask)))
  local f = S.keys[tonumber(ev.xkey.keycode) .. ":" .. st]
  if f then f() end
end

handlers[ButtonPress] = function(ev)
  local c = find(ev.xbutton.window)
  if c then focus(c) end
  X.XAllowEvents(S.dpy, ReplayPointer, 0)
end

local function drain()
  if not S then return end
  local ev = S.ev
  while S and X.XPending(S.dpy) > 0 do
    X.XNextEvent(S.dpy, ev)
    local h = handlers[ev.type]
    if h then
      local ok, err = pcall(h, ev)
      if not ok then notify("event " .. ev.type .. ": " .. tostring(err), vim.log.levels.ERROR) end
    end
  end
  if S then X.XFlush(S.dpy) end
end

-- ── start / stop ─────────────────────────────────────────────────────────────

local last_error = 0
local error_cb -- kept referenced so the GC never frees the callback

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
end

function M.start()
  if S then return notify("already running") end
  local display = os.getenv("DISPLAY")
  if not display or display == "" then
    return notify("$DISPLAY is not set — start Neovim inside an X session (Termux:X11)", vim.log.levels.ERROR)
  end
  local ok, err = load_x11()
  if not ok then
    return notify("can't load libX11 (pkg install libx11): " .. err, vim.log.levels.ERROR)
  end
  local dpy = X.XOpenDisplay(nil)
  if dpy == nil then return notify("can't open display " .. display, vim.log.levels.ERROR) end

  error_cb = error_cb or ffi.cast("XErrorHandler", function(_, e)
    last_error = e.error_code
    return 0 -- ignore: windows vanish mid-request all the time (BadWindow etc.)
  end)
  X.XSetErrorHandler(error_cb)

  local scr = X.XDefaultScreen(dpy)
  local root = X.XRootWindow(dpy, scr)
  -- the one-WM-per-display lock: only one client may redirect the root
  last_error = 0
  X.XSelectInput(dpy, root, bor(SubstructureRedirectMask, SubstructureNotifyMask, StructureNotifyMask))
  X.XSync(dpy, 0)
  if last_error == BadAccess then
    X.XCloseDisplay(dpy)
    return notify("another window manager is already running on " .. display, vim.log.levels.ERROR)
  end

  local cfg = vim.deepcopy(M.config)
  local sw, sh = X.XDisplayWidth(dpy, scr), X.XDisplayHeight(dpy, scr)
  S = {
    dpy = dpy, root = root, sw = sw, sh = sh, cfg = cfg,
    clients = {}, sel = {}, ws = 1, mfact = cfg.mfact,
    layout = cfg.layout or (sw >= sh and "tile" or "bstack"),
    ev = ffi.new("XEvent"),
  }
  S.atoms = {}
  for _, a in ipairs({ "WM_PROTOCOLS", "WM_DELETE_WINDOW", "_NET_ACTIVE_WINDOW", "_NET_SUPPORTED", "_NET_WM_NAME" }) do
    S.atoms[a] = X.XInternAtom(dpy, a, 0)
  end
  local sup = ffi.new("Atom[1]", S.atoms._NET_ACTIVE_WINDOW)
  X.XChangeProperty(dpy, root, S.atoms._NET_SUPPORTED, XA_ATOM, 32, 0, ffi.cast("const unsigned char*", sup), 1)

  local wid = tonumber(os.getenv("WINDOWID") or "")
  S.nvim_win = wid and key(toplevel(wid)) or nil

  X.XSetWindowBackground(dpy, root, cfg.colors.root)
  X.XClearWindow(dpy, root)
  X.XDefineCursor(dpy, root, X.XCreateFontCursor(dpy, 68)) -- XC_left_ptr
  grab_keys()
  vim.schedule(function() theme_terminal(cfg.palette_file) end)

  -- adopt windows that were already open (Neovim's own terminal, at least)
  local r, p = ffi.new("Window[1]"), ffi.new("Window[1]")
  local kids, nk = ffi.new("Window*[1]"), ffi.new("unsigned int[1]")
  if X.XQueryTree(dpy, root, r, p, kids, nk) ~= 0 then
    local wins = {}
    for i = 0, nk[0] - 1 do wins[#wins + 1] = kids[0][i] end
    if kids[0] ~= nil then X.XFree(kids[0]) end
    local wa = ffi.new("XWindowAttributes")
    for _, w in ipairs(wins) do
      if X.XGetWindowAttributes(dpy, w, wa) ~= 0 and wa.override_redirect == 0 and wa.map_state == IsViewable then
        manage(w, wa)
      end
    end
  end
  for _, c in ipairs(S.clients) do
    if c.nvim then S.sel[c.ws] = c end -- start with Neovim focused
  end
  arrange()

  -- watch the X connection from libuv: no blocking, Neovim stays responsive
  S.poll = vim.uv.new_poll(X.XConnectionNumber(dpy))
  S.poll:start("r", function() vim.schedule(drain) end)
  -- Xlib can read events into its own queue during our requests, after the fd
  -- went quiet; a slow tick picks those up.
  S.timer = vim.uv.new_timer()
  S.timer:start(200, 200, function() vim.schedule(drain) end)
  drain()

  S.augroup = vim.api.nvim_create_augroup("Nx11wm", { clear = true })
  vim.api.nvim_create_autocmd("VimLeavePre", { group = S.augroup, callback = function() M.stop(true) end })
  notify(("managing %s (%dx%d, %s, mod=%s)"):format(display, sw, sh, S.layout, cfg.mod))
end

function M.stop(quiet)
  if not S then return quiet or notify("not running") end
  local s = S
  S = nil
  s.poll:stop(); s.poll:close()
  s.timer:stop(); s.timer:close()
  pcall(vim.api.nvim_del_augroup_by_id, s.augroup)
  -- bring every window back on-screen so nothing is lost on a hidden workspace
  for _, c in ipairs(s.clients) do
    if c.ws ~= s.ws then X.XMoveWindow(s.dpy, c.win, 0, 0) end
  end
  X.XUngrabKey(s.dpy, 0, AnyModifier, s.root) -- 0 = AnyKey
  X.XSelectInput(s.dpy, s.root, 0)
  X.XSync(s.dpy, 0)
  X.XCloseDisplay(s.dpy)
  if not quiet then notify("stopped") end
end

function M.status()
  if not S then return print("nx11wm: not running") end
  local lines = { ("nx11wm: workspace %d, layout %s, master %.0f%%"):format(S.ws, S.layout, S.mfact * 100) }
  for _, c in ipairs(S.clients) do
    c.name = title(c.win)
    lines[#lines + 1] = ("  [%d] %s0x%x %s%s%s"):format(c.ws, c == S.sel[c.ws] and "*" or " ", c.win,
      c.name ~= "" and c.name or "?", c.nvim and "  (nvim)" or "", c.floating and "  (float)" or "")
  end
  print(table.concat(lines, "\n"))
end

M.running = function() return S ~= nil end

-- :Nx11wm <sub> [arg]
local SUB = {
  start = M.start, stop = function() M.stop() end, status = M.status,
  next = A.next, prev = A.prev, zoom = A.zoom, close = A.close, float = A.float,
  layout = A.layout, view = A.view, send = A.send, nvim = A.nvim,
  term = A.terminal, launcher = A.launcher, spawn = A.spawn,
  grow = function() A.mfact(0.05) end, shrink = function() A.mfact(-0.05) end,
}
M.subcommands = vim.tbl_keys(SUB)
table.sort(M.subcommands)

function M.cmd(args)
  local sub = args[1] or "start"
  local f = SUB[sub]
  if not f then return notify("unknown subcommand " .. sub, vim.log.levels.WARN) end
  if sub ~= "start" and sub ~= "stop" and sub ~= "status" and not S then
    return notify("not running — :Nx11wm start", vim.log.levels.WARN)
  end
  f(table.concat(args, " ", 2))
  if S then drain() end
end

return M
