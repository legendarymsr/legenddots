-- :Nwc — NWC (Neovim Wayland Compositor): Neovim as the brain of a tiny Wayland compositor (wlroots 0.20)
--
-- The Wayland sibling of nx11wm.lua. :Nwc start runs the compositor as a job and
-- opens foot with Neovim inside it; from then on Neovim sends one-line
-- commands over a Unix socket (focus next, close, exec foot, ...) and the C
-- side only draws. Inside the compositor $NWC_SOCK is set, so the Neovim in
-- foot (or any other) controls it with no setup. A few Alt keys are caught by
-- the compositor itself and work in any window (see the header of C_SRC).
--
-- The compositor's C source is embedded at the bottom of this file (C_SRC).
-- :Nwc start compiles it once into ~/.cache/nwc/nwc-<hash> (needs cc,
-- pkg-config, wlroots-0.20, wayland-protocols, xkbcommon, xcb); :Nwc build
-- forces a rebuild.
--
-- Only loaded on :Nwc (init.lua defines a stub), so it costs nothing and
-- can't break Neovim when there's no compositor.

local M = {}

-- Defaults; override with require("nwc").setup({ ... }) before :Nwc start.
M.config = {
  -- foot's csd=none: no titlebars, nwc has no decorations to offer
  terminal = nil,        -- nil = $NWC_TERMINAL or "foot -o csd.preferred=none"
  launcher = nil,        -- nil = $NWC_LAUNCHER or built-in Neovim fuzzy finder (lua/launcher.lua)
  startup = nil,         -- first window; nil = a terminal running nvim
  sock = nil,            -- nil = $XDG_RUNTIME_DIR/nwc.sock
  scale = nil,           -- nil = $NWC_SCALE; output scale (e.g. 2 or 2.5)
}

local job, errs, sock
local C_SRC -- set at the bottom of the file

local function notify(msg, lvl)
  vim.schedule(function() vim.notify("nwc: " .. msg, lvl or vim.log.levels.INFO) end)
end

-- the compositor: <cache>/nwc-<hash of C_SRC>, compiled on first use (or when forced).
-- Returns the binary, or nil and the compiler output.
function M.build(force)
  local dir = (vim.env.XDG_CACHE_HOME or (vim.env.HOME .. "/.cache")) .. "/nwc"
  local bin = dir .. "/nwc-" .. vim.fn.sha256(C_SRC):sub(1, 12)
  if not force and vim.fn.executable(bin) == 1 then return bin end
  vim.fn.mkdir(dir, "p")
  local f = assert(io.open(dir .. "/nwc.c", "w"))
  f:write(C_SRC)
  f:close()
  local out = vim.fn.system({ "sh", "-c", [[
set -e; cd "$1"; P="wlroots-0.20 wayland-server xkbcommon xcb xcb-randr"
"$(pkg-config --variable=wayland_scanner wayland-scanner)" server-header \
  "$(pkg-config --variable=pkgdatadir wayland-protocols)/stable/xdg-shell/xdg-shell.xml" xdg-shell-protocol.h
${CC:-cc} -std=gnu11 -Os -Wall -Wextra -Wno-unused-parameter -DWLR_USE_UNSTABLE -I. $CFLAGS \
  $(pkg-config --cflags $P) -o "$2.tmp" nwc.c $(pkg-config --libs $P)
mv "$2.tmp" "$2"]], "sh", dir, bin })
  if vim.v.shell_error ~= 0 then return nil, out end
  return bin
end

local function terminal()
  return M.config.terminal or os.getenv("NWC_TERMINAL") or "foot -o csd.preferred=none"
end

local function external_launcher()
  if M.config.launcher and M.config.launcher ~= "" then return M.config.launcher end
  local env = os.getenv("NWC_LAUNCHER")
  if env and env ~= "" then return env end
  return nil
end

-- in a terminal that stays open until Enter (so fastfetch, ls ... can be read)
local function term_exec(cmd)
  local t = terminal()
  return t .. (t:match("^%S+") == "foot" and "" or " -e") .. " sh -c " .. vim.fn.shellescape(require("launcher").hold(cmd))
end

-- ── socket ───────────────────────────────────────────────────────────────────

local function sock_path()
  local env = os.getenv("NWC_SOCK")
  return sock or (env ~= "" and env or nil)
end

-- M.send("focus next"): one command, one connection; done() runs once it is written (or failed)
function M.send(cmd, quiet, done)
  done = done or function() end
  local path = sock_path()
  if not path then
    if not quiet then notify("not running — :Nwc start", vim.log.levels.WARN) end
    return done()
  end
  local pipe = vim.uv.new_pipe(false)
  pipe:connect(path, function(err)
    if err then
      pipe:close()
      if not quiet then notify("can't reach " .. path .. " (" .. err .. ")", vim.log.levels.ERROR) end
      return done()
    end
    pipe:write(cmd .. "\n", function()
      pipe:shutdown(function() pipe:close() done() end)
    end)
  end)
end

local function exec_entry(e) return "exec " .. (e.terminal and term_exec(e.cmd) or e.cmd) end

function M.launcher()
  local ext = external_launcher()
  if ext then return M.send("exec " .. ext) end
  if not sock_path() then return notify("not running — :Nwc start", vim.log.levels.WARN) end
  vim.schedule(function()
    require("launcher").open({ title = "NWC Launcher", on_select = function(e) M.send(exec_entry(e)) end })
  end)
end

-- Alt+d: the compositor runs this in a bare `nvim -u NONE` in a terminal window.
-- Only the config dir, telescope and plenary go on 'rtp'; quits on pick or cancel.
function M.popup()
  local data = vim.fn.stdpath("data")
  for _, p in ipairs(vim.fn.glob(data .. "/site/pack/*/*/{plenary,telescope}.nvim", false, true)) do
    vim.opt.rtp:append(p)
  end
  for k, v in pairs({ termguicolors = true, laststatus = 0, cmdheight = 0, showmode = false,
    ruler = false, number = false, signcolumn = "no" }) do vim.o[k] = v end
  local picked
  local quit = vim.schedule_wrap(function() vim.cmd("qa!") end)
  for _, k in ipairs({ "q", "<C-c>" }) do vim.keymap.set("n", k, quit) end
  -- cancelled (Esc, <C-c>, q, :q, ...): the prompt window is gone and nothing was picked
  vim.api.nvim_create_autocmd("WinClosed", { callback = vim.schedule_wrap(function()
    if picked then return end
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "TelescopePrompt" then return end
    end
    vim.cmd("qa!")
  end) })
  require("launcher").open({
    title = "NWC Launcher",
    layout_config = { width = 0.99, height = 0.99 }, -- fill the floating window
    on_select = function(e) picked = true M.send(exec_entry(e), true, quit) end,
  })
end

-- ── start / stop ─────────────────────────────────────────────────────────────

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
end

function M.start(startup)
  if job or sock_path() then return notify("already running") end
  local bin, out = M.build()
  if not bin then return notify("build failed:\n" .. out, vim.log.levels.ERROR) end
  local rt = os.getenv("XDG_RUNTIME_DIR") or os.getenv("TMPDIR") or "/tmp"
  sock = M.config.sock or (rt .. "/nwc.sock")
  if startup == nil or startup == "" then
    startup = M.config.startup or (terminal() .. " nvim")
  end
  errs = {}
  -- the compositor's own Alt+Return / Alt+d use these
  local env = { XDG_RUNTIME_DIR = rt, NWC_SOCK = sock, NWC_TERMINAL = terminal() }
  local ext_launcher = external_launcher()
  if ext_launcher then env.NWC_LAUNCHER = ext_launcher end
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
  build = function()
    local bin, out = M.build(true)
    notify(bin and ("built " .. bin) or ("build failed:\n" .. out), bin and vim.log.levels.INFO or vim.log.levels.ERROR)
  end,
  next = function() M.send("focus next") end,
  prev = function() M.send("focus prev") end,
  close = function() M.send("close") end,
  full = function() M.send("fullscreen") end,
  term = function() M.send("exec " .. terminal()) end,
  launcher = M.launcher,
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

-- ── the compositor (C, wlroots 0.20) ──────────────────────────────────────────

C_SRC = [==[
// nwc — Neovim Wayland Compositor, a minimal wlroots 0.20 compositor (from tinywl, CC0).
// Master/stack tiling, no decorations, no mouse grabs. Alt keys caught in any window:
//   Alt+j/k focus next/prev  Alt+f fullscreen  Alt+Shift+c close  Alt+(Shift+)Return terminal
//   Alt+d launcher (bare Neovim + Telescope, or $NWC_LAUNCHER)  Alt+Esc quit   (Alt+h/l/Space: tmux's)
// Commands on $NWC_SOCK, one per line:
//   focus next|focus prev|close|fullscreen|exec <cmd>|scale <n>|quit
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
#include <wlr/backend.h>
#include <wlr/render/allocator.h>
#include <wlr/types/wlr_cursor.h>
#include <wlr/types/wlr_data_device.h>
#include <wlr/types/wlr_fractional_scale_v1.h>
#include <wlr/types/wlr_scene.h>
#include <wlr/types/wlr_subcompositor.h>
#include <wlr/types/wlr_viewporter.h>
#include <wlr/types/wlr_xcursor_manager.h>
#include <wlr/types/wlr_xdg_decoration_v1.h>
#include <wlr/types/wlr_xdg_shell.h>
#include <wlr/util/log.h>
#include <xcb/randr.h>
#include <xkbcommon/xkbcommon.h>

#define ADD(sig, l, fn) ((l).notify = (fn), wl_signal_add(&(sig), &(l)))
#define RM(...) do { struct wl_listener *ls_[] = {__VA_ARGS__}; \
	for (size_t i_ = 0; i_ < sizeof ls_ / sizeof *ls_; i_++) wl_list_remove(&ls_[i_]->link); } while (0)
#define CB(name) static void name(struct wl_listener *l, void *data)
#define SELF(type, field) struct type *self = wl_container_of(l, self, field)
#define DEFAULT_TERM "foot -o csd.preferred=none"

struct toplevel { struct wl_list link; struct wlr_xdg_toplevel *xdg; struct wlr_scene_tree *tree; int full;
	struct wlr_xdg_toplevel_decoration_v1 *deco;
	struct wl_listener map, unmap, commit, destroy, fullscreen, deco_mode, deco_destroy; };
struct popup { struct wlr_xdg_popup *xdg; struct wl_listener commit, destroy; };
struct output { struct wl_list link; struct wlr_output *wlr; struct wl_listener frame, request_state, destroy; };
struct keyboard { struct wlr_keyboard *wlr; struct wl_listener modifiers, key, destroy; };

static struct {
	struct wl_display *display; struct wlr_backend *backend;
	struct wlr_renderer *renderer; struct wlr_allocator *allocator;
	struct wlr_scene *scene; struct wlr_scene_output_layout *scene_layout;
	struct wlr_output_layout *layout; struct wlr_xdg_shell *xdg_shell; struct wlr_seat *seat;
	struct wlr_cursor *cursor; struct wlr_xcursor_manager *xcursor;
	struct wl_list toplevels, outputs;
	struct toplevel *focus;
	float scale;
	int pw, ph;             // X root / output size in pixels (0 = preferred mode)
	xcb_connection_t *xcb; xcb_window_t xroot; uint8_t randr_base; // randr_base 0: no RandR
	char sock[108];
	struct wl_listener new_output, new_toplevel, new_popup, layout_change, new_input,
		motion, motion_abs, button, axis, frame, set_cursor, set_selection, new_deco;
} S;
static void run(const char *line);
static struct toplevel *first(void) {
	return wl_list_empty(&S.toplevels) ? NULL : wl_container_of(S.toplevels.next, (struct toplevel *)0, link);
}
static const char *env_or(const char *name, const char *def) {
	const char *v = getenv(name);
	return v && *v ? v : def;
}
// the Alt+d launcher (foot -a nwc-launcher) floats, centred, above the tiles
static int floating(struct toplevel *t) { return t->xdg->app_id && !strcmp(t->xdg->app_id, "nwc-launcher"); }
static void arrange(void) {
	struct wlr_box b = {0};
	wlr_output_layout_get_box(S.layout, NULL, &b);
	int n = 0, i = 0, wide = b.width >= b.height;
	struct toplevel *t;
	wl_list_for_each(t, &S.toplevels, link) n += !floating(t);
	wl_list_for_each(t, &S.toplevels, link) {
		struct wlr_box r = b;
		int fl = floating(t);
		if (fl) {
			if (!t->full) {
				r.width = b.width * 3 / 4 < 640 ? b.width * 3 / 4 : 640;
				r.height = b.height * 45 / 100 < 420 ? b.height * 45 / 100 : 420;
				r.x += (b.width - r.width) / 2, r.y += (b.height - r.height) / 2;
			}
			wlr_scene_node_raise_to_top(&t->tree->node);
		} else if (!t->full && n > 1) {
			// landscape: master left, stack right; portrait: master top, stack below
			int *pos = wide ? &r.x : &r.y, *len = wide ? &r.width : &r.height;
			int *spos = wide ? &r.y : &r.x, *slen = wide ? &r.height : &r.width;
			int half = *len / 2;
			if (i == 0) *len = half;
			else {
				*pos += half; *len -= half;
				*slen /= n - 1; *spos += (i - 1) * *slen;
			}
		}
		i += !fl;
		wlr_scene_node_set_position(&t->tree->node, r.x, r.y);
		wlr_xdg_toplevel_set_fullscreen(t->xdg, t->full);
		// tiled: fill the tile exactly (foot would otherwise snap to whole cells)
		wlr_xdg_toplevel_set_tiled(t->xdg, t->full || fl ? WLR_EDGE_NONE :
			WLR_EDGE_TOP | WLR_EDGE_BOTTOM | WLR_EDGE_LEFT | WLR_EDGE_RIGHT);
		wlr_xdg_toplevel_set_size(t->xdg, r.width, r.height);
	}
}
static void focus(struct toplevel *t) {
	if (S.focus == t) return;
	if (S.focus) wlr_xdg_toplevel_set_activated(S.focus->xdg, false);
	S.focus = t;
	wlr_scene_node_raise_to_top(&t->tree->node);
	wlr_xdg_toplevel_set_activated(t->xdg, true);
	struct wlr_keyboard *kb = wlr_seat_get_keyboard(S.seat);
	if (kb) wlr_seat_keyboard_notify_enter(S.seat, t->xdg->base->surface,
		kb->keycodes, kb->num_keycodes, &kb->modifiers);
}
static void cycle(int dir) {
	struct wl_list *l = S.focus ? &S.focus->link : &S.toplevels;
	l = dir > 0 ? l->next : l->prev;
	if (l == &S.toplevels) l = dir > 0 ? l->next : l->prev;
	if (l != &S.toplevels) focus(wl_container_of(l, (struct toplevel *)0, link));
}
static void spawn(const char *cmd) {
	if (fork() == 0) {
		signal(SIGCHLD, SIG_DFL);
		setsid();
		execl("/bin/sh", "sh", "-c", cmd, (char *)NULL);
		_exit(1);
	}
}

// Alt+d: a bare Neovim (no init.lua, plugins, swap or shada) showing only the launcher
static void launcher(void) {
	const char *ext = env_or("NWC_LAUNCHER", NULL);
	if (ext) return spawn(ext);
	const char *term = env_or("NWC_TERMINAL", DEFAULT_TERM);
	int foot = !strncmp(term, "foot", 4) && (!term[4] || term[4] == ' '); // other terminals just tile
	char cmd[512];
	snprintf(cmd, sizeof cmd, "%s%s nvim -u NONE --noplugin -n -i NONE -c \"lua "
		"vim.opt.rtp:prepend(vim.fn.stdpath('config')) require('nwc').popup()\"",
		term, foot ? " -a nwc-launcher" : "");
	spawn(cmd);
}

// ---- keyboard

static int alt_key(xkb_keysym_t sym, int shift) {
	if (sym == XKB_KEY_Escape) run("quit");
	else if (sym == XKB_KEY_Return) spawn(env_or("NWC_TERMINAL", DEFAULT_TERM));
	else if (shift) { if (sym != 'c') return 0; run("close"); }
	else if (sym == 'j') run("focus next");
	else if (sym == 'k') run("focus prev");
	else if (sym == 'f') run("fullscreen");
	else if (sym == 'd') launcher();
	else return 0;
	return 1;
}
CB(kb_modifiers) {
	SELF(keyboard, modifiers);
	wlr_seat_set_keyboard(S.seat, self->wlr);
	wlr_seat_keyboard_notify_modifiers(S.seat, &self->wlr->modifiers);
}
CB(kb_key) {
	SELF(keyboard, key);
	struct wlr_keyboard_key_event *e = data;
	static unsigned char eaten[32]; // keycodes whose press we took, so the release is dropped too
	unsigned kc = e->keycode & 255, bit = 1u << kc % 8;
	if (e->state == WL_KEYBOARD_KEY_STATE_RELEASED && (eaten[kc / 8] & bit)) {
		eaten[kc / 8] &= ~bit;
		return;
	}
	uint32_t mods = wlr_keyboard_get_modifiers(self->wlr);
	if (e->state == WL_KEYBOARD_KEY_STATE_PRESSED && (mods & WLR_MODIFIER_ALT) &&
			!(mods & (WLR_MODIFIER_CTRL | WLR_MODIFIER_LOGO))) {
		const xkb_keysym_t *syms;
		int n = xkb_state_key_get_syms(self->wlr->xkb_state, e->keycode + 8, &syms);
		for (int i = 0; i < n; i++)
			if (alt_key(xkb_keysym_to_lower(syms[i]), mods & WLR_MODIFIER_SHIFT)) {
				eaten[kc / 8] |= bit;
				return;
			}
	}
	wlr_seat_set_keyboard(S.seat, self->wlr);
	wlr_seat_keyboard_notify_key(S.seat, e->time_msec, e->keycode, e->state);
}
CB(kb_destroy) { SELF(keyboard, destroy); RM(&self->modifiers, &self->key, &self->destroy); free(self); }
CB(new_input) {
	struct wlr_input_device *dev = data;
	if (dev->type == WLR_INPUT_DEVICE_POINTER) wlr_cursor_attach_input_device(S.cursor, dev);
	if (dev->type != WLR_INPUT_DEVICE_KEYBOARD) return;
	struct keyboard *k = calloc(1, sizeof *k);
	k->wlr = wlr_keyboard_from_input_device(dev);
	struct xkb_context *ctx = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
	struct xkb_keymap *map = xkb_keymap_new_from_names(ctx, NULL, XKB_KEYMAP_COMPILE_NO_FLAGS);
	wlr_keyboard_set_keymap(k->wlr, map);
	xkb_keymap_unref(map);
	xkb_context_unref(ctx);
	wlr_keyboard_set_repeat_info(k->wlr, 25, 600);
	ADD(k->wlr->events.modifiers, k->modifiers, kb_modifiers);
	ADD(k->wlr->events.key, k->key, kb_key);
	ADD(dev->events.destroy, k->destroy, kb_destroy);
	wlr_seat_set_keyboard(S.seat, k->wlr);
}

// ---- pointer: enter/motion/click-to-focus, nothing else

static struct toplevel *toplevel_at(struct wlr_surface **s, double *sx, double *sy) {
	struct wlr_scene_node *node = wlr_scene_node_at(&S.scene->tree.node, S.cursor->x, S.cursor->y, sx, sy);
	if (!node || node->type != WLR_SCENE_NODE_BUFFER) return NULL;
	struct wlr_scene_surface *ss = wlr_scene_surface_try_from_buffer(wlr_scene_buffer_from_node(node));
	if (!ss) return NULL;
	*s = ss->surface;
	struct wlr_scene_tree *t = node->parent;
	while (t && !t->node.data) t = t->node.parent;
	return t ? t->node.data : NULL;
}
static void motion(uint32_t time) {
	double sx, sy;
	struct wlr_surface *s = NULL;
	if (!toplevel_at(&s, &sx, &sy)) wlr_cursor_set_xcursor(S.cursor, S.xcursor, "default");
	if (!s) return wlr_seat_pointer_clear_focus(S.seat);
	wlr_seat_pointer_notify_enter(S.seat, s, sx, sy);
	wlr_seat_pointer_notify_motion(S.seat, time, sx, sy);
}
CB(on_motion) {
	struct wlr_pointer_motion_event *e = data;
	wlr_cursor_move(S.cursor, &e->pointer->base, e->delta_x, e->delta_y);
	motion(e->time_msec);
}
CB(on_motion_abs) {
	struct wlr_pointer_motion_absolute_event *e = data;
	wlr_cursor_warp_absolute(S.cursor, &e->pointer->base, e->x, e->y);
	motion(e->time_msec);
}
CB(on_button) {
	struct wlr_pointer_button_event *e = data;
	wlr_seat_pointer_notify_button(S.seat, e->time_msec, e->button, e->state);
	double sx, sy;
	struct wlr_surface *s = NULL;
	struct toplevel *t;
	if (e->state == WL_POINTER_BUTTON_STATE_PRESSED && (t = toplevel_at(&s, &sx, &sy))) focus(t);
}
CB(on_axis) {
	struct wlr_pointer_axis_event *e = data;
	wlr_seat_pointer_notify_axis(S.seat, e->time_msec, e->orientation, e->delta,
		e->delta_discrete, e->source, e->relative_direction);
}
CB(on_frame) { wlr_seat_pointer_notify_frame(S.seat); }
CB(on_set_cursor) {
	struct wlr_seat_pointer_request_set_cursor_event *e = data;
	if (S.seat->pointer_state.focused_client == e->seat_client)
		wlr_cursor_set_surface(S.cursor, e->surface, e->hotspot_x, e->hotspot_y);
}
CB(on_set_selection) {
	struct wlr_seat_request_set_selection_event *e = data;
	wlr_seat_set_selection(S.seat, e->source, e->serial);
}

// ---- windows

CB(tl_map) {
	SELF(toplevel, map);
	wl_list_insert(S.toplevels.prev, &self->link); // append: first window stays master
	focus(self);
	arrange();
}
CB(tl_unmap) {
	SELF(toplevel, unmap);
	wl_list_remove(&self->link);
	if (S.focus == self) {
		S.focus = NULL;
		if (first()) focus(first());
		else wlr_seat_keyboard_notify_clear_focus(S.seat);
	}
	arrange();
}
// server-side decorations, i.e. none: clients drop their titlebars and borders
static void deco_apply(struct toplevel *t) {
	if (t->deco && t->xdg->base->initialized)
		wlr_xdg_toplevel_decoration_v1_set_mode(t->deco, WLR_XDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE);
}
CB(deco_mode) { SELF(toplevel, deco_mode); deco_apply(self); }
CB(deco_destroy) { SELF(toplevel, deco_destroy); RM(&self->deco_mode, &self->deco_destroy); self->deco = NULL; }
CB(new_deco) {
	struct wlr_xdg_toplevel_decoration_v1 *d = data;
	struct wlr_scene_tree *tree = d->toplevel->base->data;
	struct toplevel *t = tree ? tree->node.data : NULL;
	if (!t) return;
	t->deco = d;
	ADD(d->events.request_mode, t->deco_mode, deco_mode);
	ADD(d->events.destroy, t->deco_destroy, deco_destroy);
	deco_apply(t);
}
CB(tl_commit) {
	SELF(toplevel, commit);
	wlr_fractional_scale_v1_notify_scale(self->xdg->base->surface, S.scale);
	if (!self->xdg->base->initial_commit) return;
	wlr_xdg_toplevel_set_size(self->xdg, 0, 0);
	deco_apply(self);
}
CB(tl_fullscreen) { // client requests (F11 and the like)
	SELF(toplevel, fullscreen);
	self->full = self->xdg->requested.fullscreen;
	arrange();
}
CB(tl_destroy) {
	SELF(toplevel, destroy);
	RM(&self->map, &self->unmap, &self->commit, &self->destroy, &self->fullscreen);
	if (self->deco) RM(&self->deco_mode, &self->deco_destroy);
	free(self);
}
CB(new_toplevel) {
	struct wlr_xdg_toplevel *x = data;
	struct toplevel *t = calloc(1, sizeof *t);
	t->xdg = x;
	t->tree = wlr_scene_xdg_surface_create(&S.scene->tree, x->base);
	t->tree->node.data = t;
	x->base->data = t->tree; // popups look this up to attach to the parent
	ADD(x->base->surface->events.map, t->map, tl_map);
	ADD(x->base->surface->events.unmap, t->unmap, tl_unmap);
	ADD(x->base->surface->events.commit, t->commit, tl_commit);
	ADD(x->events.destroy, t->destroy, tl_destroy);
	ADD(x->events.request_fullscreen, t->fullscreen, tl_fullscreen);
}

// ---- popups (menus, dropdowns): kept inside the output layout

CB(popup_commit) {
	SELF(popup, commit);
	struct wlr_xdg_popup *xdg = self->xdg;
	wlr_fractional_scale_v1_notify_scale(xdg->base->surface, S.scale);
	if (!xdg->base->initial_commit) return;
	struct wlr_surface *root = xdg->parent;
	struct wlr_xdg_popup *p;
	while ((p = wlr_xdg_popup_try_from_wlr_surface(root))) root = p->parent;
	struct wlr_xdg_surface *xs = wlr_xdg_surface_try_from_wlr_surface(root);
	if (xs && xs->data) {
		int lx, ly;
		wlr_scene_node_coords(&((struct wlr_scene_tree *)xs->data)->node, &lx, &ly);
		struct wlr_box box = {0};
		wlr_output_layout_get_box(S.layout, NULL, &box);
		box.x -= lx;
		box.y -= ly;
		wlr_xdg_popup_unconstrain_from_box(xdg, &box);
	}
	wlr_xdg_surface_schedule_configure(xdg->base);
}
CB(popup_destroy) { SELF(popup, destroy); RM(&self->commit, &self->destroy); free(self); }
CB(new_popup) {
	struct wlr_xdg_popup *xdg = data;
	struct wlr_xdg_surface *parent = wlr_xdg_surface_try_from_wlr_surface(xdg->parent);
	if (!parent || !parent->data) return;
	struct popup *p = calloc(1, sizeof *p);
	p->xdg = xdg;
	xdg->base->data = wlr_scene_xdg_surface_create(parent->data, xdg->base);
	ADD(xdg->base->surface->events.commit, p->commit, popup_commit);
	ADD(xdg->events.destroy, p->destroy, popup_destroy);
}

// ---- outputs

CB(out_frame) {
	SELF(output, frame);
	struct wlr_scene_output *so = wlr_scene_get_scene_output(S.scene, self->wlr);
	struct timespec now;
	wlr_scene_output_commit(so, NULL);
	clock_gettime(CLOCK_MONOTONIC, &now);
	wlr_scene_output_send_frame_done(so, &now);
}
CB(out_request_state) {
	SELF(output, request_state);
	wlr_output_commit_state(self->wlr, ((const struct wlr_output_event_request_state *)data)->state);
}
CB(out_destroy) {
	SELF(output, destroy);
	RM(&self->frame, &self->request_state, &self->destroy);
	wl_list_remove(&self->link);
	free(self);
	if (wl_list_empty(&S.outputs)) wl_display_terminate(S.display); // window closed
}
static float snap_scale(float s) { s = s < 1 ? 1 : s > 8 ? 8 : s; return (int)(s * 4 + 0.5f) / 4.f; }
// commit with S.scale and, on the X11 backend, the root size
static void commit_output(struct wlr_output *wo) {
	struct wlr_output_state st;
	struct wlr_output_mode *m;
	wlr_output_state_init(&st);
	wlr_output_state_set_enabled(&st, true);
	wlr_output_state_set_scale(&st, S.scale);
	if (S.pw > 0 && S.ph > 0) wlr_output_state_set_custom_mode(&st, S.pw, S.ph, 0);
	else if ((m = wlr_output_preferred_mode(wo))) wlr_output_state_set_mode(&st, m);
	wlr_output_commit_state(wo, &st);
	wlr_output_state_finish(&st);
}
static void commit_outputs(void) {
	struct output *o;
	struct toplevel *t;
	wl_list_for_each(o, &S.outputs, link) commit_output(o->wlr);
	if (S.xcursor) {
		wlr_xcursor_manager_load(S.xcursor, S.scale);
		wlr_cursor_set_xcursor(S.cursor, S.xcursor, "default");
	}
	wl_list_for_each(t, &S.toplevels, link)
		wlr_fractional_scale_v1_notify_scale(t->xdg->base->surface, S.scale);
	arrange();
}
CB(new_output) {
	struct wlr_output *wo = data;
	wlr_output_init_render(wo, S.allocator, S.renderer);
	commit_output(wo);
	struct output *o = calloc(1, sizeof *o);
	o->wlr = wo;
	ADD(wo->events.frame, o->frame, out_frame);
	ADD(wo->events.request_state, o->request_state, out_request_state);
	ADD(wo->events.destroy, o->destroy, out_destroy);
	wl_list_insert(&S.outputs, &o->link);
	struct wlr_output_layout_output *lo = wlr_output_layout_add_auto(S.layout, wo);
	wlr_scene_output_layout_add_output(S.scene_layout, lo, wlr_scene_output_create(S.scene, wo));
}
CB(layout_change) { arrange(); }

// ---- X11 (Termux:X11 / nested): follow root resizes via RandR / ConfigureNotify

static int on_xcb(int fd, uint32_t mask, void *data) {
	xcb_generic_event_t *ev;
	while ((ev = xcb_poll_for_event(S.xcb))) {
		uint8_t t = ev->response_type & 0x7f;
		int w = 0, h = 0;
		if (S.randr_base && t == S.randr_base + XCB_RANDR_SCREEN_CHANGE_NOTIFY) {
			xcb_randr_screen_change_notify_event_t *e = (void *)ev;
			w = e->width, h = e->height;
		} else if (t == XCB_CONFIGURE_NOTIFY) {
			xcb_configure_notify_event_t *e = (void *)ev;
			if (e->window == S.xroot) w = e->width, h = e->height;
		}
		free(ev);
		if (w <= 0 || h <= 0 || (w == S.pw && h == S.ph)) continue;
		S.pw = w, S.ph = h;
		wlr_log(WLR_INFO, "nwc: output %dx%d, scale %.2f (logical %dx%d)",
			w, h, S.scale, (int)(w / S.scale), (int)(h / S.scale));
		commit_outputs();
	}
	if (xcb_connection_has_error(S.xcb)) wlr_log(WLR_ERROR, "nwc: xcb connection lost");
	return 0;
}
// returns the X screen (initial size + DPI), or NULL without X
static xcb_screen_t *x_init(void) {
	if (!getenv("DISPLAY")) return NULL;
	S.xcb = xcb_connect(NULL, NULL);
	if (xcb_connection_has_error(S.xcb)) return xcb_disconnect(S.xcb), S.xcb = NULL, NULL;
	xcb_screen_t *s = xcb_setup_roots_iterator(xcb_get_setup(S.xcb)).data;
	if (!s) return NULL;
	S.xroot = s->root;
	const xcb_query_extension_reply_t *ext = xcb_get_extension_data(S.xcb, &xcb_randr_id);
	if (ext && ext->present) {
		free(xcb_randr_query_version_reply(S.xcb, xcb_randr_query_version(S.xcb, 1, 3), NULL));
		S.randr_base = ext->first_event;
		xcb_randr_select_input(S.xcb, S.xroot, XCB_RANDR_NOTIFY_MASK_SCREEN_CHANGE);
	}
	uint32_t val = XCB_EVENT_MASK_STRUCTURE_NOTIFY;
	xcb_change_window_attributes(S.xcb, S.xroot, XCB_CW_EVENT_MASK, &val);
	xcb_flush(S.xcb);
	wl_event_loop_add_fd(wl_display_get_event_loop(S.display),
		xcb_get_file_descriptor(S.xcb), WL_EVENT_READABLE, on_xcb, NULL);
	return s;
}

// ---- control socket

static void run(const char *line) {
	if (!strcmp(line, "focus next")) cycle(1);
	else if (!strcmp(line, "focus prev")) cycle(-1);
	else if (!strcmp(line, "close")) { if (S.focus) wlr_xdg_toplevel_send_close(S.focus->xdg); }
	else if (!strcmp(line, "fullscreen")) { if (S.focus) S.focus->full = !S.focus->full, arrange(); }
	else if (!strncmp(line, "exec ", 5)) spawn(line + 5);
	else if (!strncmp(line, "scale ", 6)) {
		float n = snap_scale(strtof(line + 6, NULL));
		if (n == S.scale) return;
		S.scale = n;
		wlr_log(WLR_INFO, "nwc: scale %.2f", S.scale);
		commit_outputs();
	} else if (!strcmp(line, "quit")) wl_display_terminate(S.display);
	else wlr_log(WLR_ERROR, "nwc: unknown command '%s'", line);
}
static int on_conn(int fd, uint32_t mask, void *data) {
	struct wl_event_source **src = data;
	char buf[1024];
	ssize_t n = read(fd, buf, sizeof buf - 1);
	if (n < 0 && (errno == EAGAIN || errno == EINTR)) return 0;
	if (n > 0) {
		buf[n] = 0;
		for (char *l = strtok(buf, "\n"); l; l = strtok(NULL, "\n")) run(l);
		return 0;
	}
	wl_event_source_remove(*src);
	close(fd);
	free(src);
	return 0;
}
static int on_accept(int fd, uint32_t mask, void *data) {
	int c = accept4(fd, NULL, NULL, SOCK_CLOEXEC | SOCK_NONBLOCK);
	if (c < 0) return 0;
	struct wl_event_source **src = malloc(sizeof *src);
	*src = wl_event_loop_add_fd(wl_display_get_event_loop(S.display), c, WL_EVENT_READABLE, on_conn, src);
	return 0;
}
static int listen_sock(void) {
	struct sockaddr_un a = {.sun_family = AF_UNIX};
	const char *env = getenv("NWC_SOCK");
	if (env) snprintf(S.sock, sizeof S.sock, "%s", env);
	else snprintf(S.sock, sizeof S.sock, "%s/nwc.sock", env_or("XDG_RUNTIME_DIR", "/tmp"));
	snprintf(a.sun_path, sizeof a.sun_path, "%s", S.sock);
	int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
	mode_t old = umask(077); // only we may talk to it: it can exec
	unlink(S.sock);
	int bad = fd < 0 || bind(fd, (struct sockaddr *)&a, sizeof a) < 0 || listen(fd, 4) < 0;
	umask(old);
	if (bad) return -1;
	setenv("NWC_SOCK", S.sock, 1);
	wl_event_loop_add_fd(wl_display_get_event_loop(S.display), fd, WL_EVENT_READABLE, on_accept, NULL);
	return 0;
}
#define DIE(...) return wlr_log(WLR_ERROR, __VA_ARGS__), 1

int main(int argc, char *argv[]) {
	wlr_log_init(WLR_INFO, NULL);
	char *startup = NULL;
	if (argc == 3 && !strcmp(argv[1], "-s")) startup = argv[2];
	else if (argc != 1) return fprintf(stderr, "usage: nwc [-s command]\n"), 1;
	signal(SIGCHLD, SIG_IGN); // reaped for us; spawn() restores it for children

	S.display = wl_display_create();
	if (!(S.backend = wlr_backend_autocreate(wl_display_get_event_loop(S.display), NULL))) DIE("no backend");
	if (!(S.renderer = wlr_renderer_autocreate(S.backend))) DIE("no renderer");
	wlr_renderer_init_wl_display(S.renderer, S.display);
	if (!(S.allocator = wlr_allocator_autocreate(S.backend, S.renderer))) DIE("no allocator");
	wlr_compositor_create(S.display, 5, S.renderer);
	wlr_subcompositor_create(S.display);
	wlr_data_device_manager_create(S.display);
	wlr_viewporter_create(S.display);
	wlr_fractional_scale_manager_v1_create(S.display, 1);
	ADD(wlr_xdg_decoration_manager_v1_create(S.display)->events.new_toplevel_decoration, S.new_deco, new_deco);

	// scale: $NWC_SCALE, else the X screen's DPI / 96, snapped to quarters
	wl_list_init(&S.outputs);
	int mm_w = 0, mm_h = 0;
	xcb_screen_t *xs = x_init();
	if (xs) {
		S.pw = xs->width_in_pixels, S.ph = xs->height_in_pixels;
		mm_w = xs->width_in_millimeters, mm_h = xs->height_in_millimeters;
	}
	const char *se = env_or("NWC_SCALE", NULL);
	if (se) S.scale = snap_scale(strtof(se, NULL));
	else if (mm_w > 0 && mm_h > 0) S.scale = snap_scale((S.pw * 25.4f / mm_w + S.ph * 25.4f / mm_h) / 2 / 96);
	else S.scale = 1;
	wlr_log(WLR_INFO, "nwc: scale %.2f%s", S.scale, se ? " (NWC_SCALE)" : mm_w > 0 ? " (from dpi)" : "");

	S.layout = wlr_output_layout_create(S.display);
	S.scene = wlr_scene_create();
	S.scene_layout = wlr_scene_attach_output_layout(S.scene, S.layout);
	ADD(S.backend->events.new_output, S.new_output, new_output);
	ADD(S.layout->events.change, S.layout_change, layout_change);
	wl_list_init(&S.toplevels);
	S.xdg_shell = wlr_xdg_shell_create(S.display, 3);
	ADD(S.xdg_shell->events.new_toplevel, S.new_toplevel, new_toplevel);
	ADD(S.xdg_shell->events.new_popup, S.new_popup, new_popup);

	S.cursor = wlr_cursor_create();
	wlr_cursor_attach_output_layout(S.cursor, S.layout);
	S.xcursor = wlr_xcursor_manager_create(NULL, 24);
	ADD(S.cursor->events.motion, S.motion, on_motion);
	ADD(S.cursor->events.motion_absolute, S.motion_abs, on_motion_abs);
	ADD(S.cursor->events.button, S.button, on_button);
	ADD(S.cursor->events.axis, S.axis, on_axis);
	ADD(S.cursor->events.frame, S.frame, on_frame);
	S.seat = wlr_seat_create(S.display, "seat0");
	wlr_seat_set_capabilities(S.seat, WL_SEAT_CAPABILITY_POINTER | WL_SEAT_CAPABILITY_KEYBOARD);
	ADD(S.backend->events.new_input, S.new_input, new_input);
	ADD(S.seat->events.request_set_cursor, S.set_cursor, on_set_cursor);
	ADD(S.seat->events.request_set_selection, S.set_selection, on_set_selection);

	const char *name = wl_display_add_socket_auto(S.display);
	if (!name) DIE("no wayland socket (is XDG_RUNTIME_DIR set?)");
	if (listen_sock() < 0) DIE("can't listen on %s", S.sock);
	if (!wlr_backend_start(S.backend)) DIE("backend failed to start");
	setenv("WAYLAND_DISPLAY", name, 1);
	if (startup) spawn(startup);
	wlr_log(WLR_INFO, "nwc on WAYLAND_DISPLAY=%s, control socket %s", name, S.sock);
	wl_display_run(S.display);

	unlink(S.sock);
	wl_display_destroy_clients(S.display);
	RM(&S.new_output, &S.layout_change, &S.new_toplevel, &S.new_popup, &S.motion, &S.motion_abs,
		&S.button, &S.axis, &S.frame, &S.new_input, &S.set_cursor, &S.set_selection, &S.new_deco);
	wlr_scene_node_destroy(&S.scene->tree.node);
	wlr_xcursor_manager_destroy(S.xcursor);
	wlr_cursor_destroy(S.cursor);
	wlr_allocator_destroy(S.allocator);
	wlr_renderer_destroy(S.renderer);
	wlr_backend_destroy(S.backend);
	wl_display_destroy(S.display);
	if (S.xcb) xcb_disconnect(S.xcb);
	return 0;
}
]==]

return M
