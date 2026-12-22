// nwc — Neovim Wayland Compositor: a minimal wlroots compositor, driven from Neovim over a socket.
// Derived from wlroots' tinywl (CC0). Master/stack tiling, no decorations,
// no mouse grabs. A few Alt keys are handled here, in whichever window has
// focus, and are not passed on to the client:
//   Alt+j / Alt+k focus next / prev     Alt+f fullscreen     Alt+Shift+c close
//   Alt+Return, Alt+Shift+Return terminal ($NWC_TERMINAL)    Alt+d Neovim launcher ($NWC_LAUNCHER overrides)
//   Alt+Esc quit
// Alt+h, Alt+l and Alt+Space are left alone (tmux uses them). Everything else
// is a text command on $NWC_SOCK (see lua/nwc.lua):
//   focus next | focus prev | close | fullscreen | exec <cmd> | scale <n> | nvim <sock> | quit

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
#include <wayland-server-core.h>
#include <wlr/backend.h>
#include <wlr/render/allocator.h>
#include <wlr/render/wlr_renderer.h>
#include <wlr/types/wlr_compositor.h>
#include <wlr/types/wlr_cursor.h>
#include <wlr/types/wlr_data_device.h>
#include <wlr/types/wlr_input_device.h>
#include <wlr/types/wlr_keyboard.h>
#include <wlr/types/wlr_output.h>
#include <wlr/types/wlr_output_layout.h>
#include <wlr/types/wlr_pointer.h>
#include <wlr/types/wlr_scene.h>
#include <wlr/types/wlr_seat.h>
#include <wlr/types/wlr_subcompositor.h>
#include <wlr/types/wlr_fractional_scale_v1.h>
#include <wlr/types/wlr_viewporter.h>
#include <wlr/types/wlr_xdg_shell.h>
#include <wlr/types/wlr_xcursor_manager.h>
#include <wlr/util/edges.h>
#include <wlr/util/log.h>
#include <xcb/randr.h>
#include <xcb/xcb.h>
#include <xkbcommon/xkbcommon.h>

struct toplevel {
	struct wl_list link;
	struct wlr_xdg_toplevel *xdg;
	struct wlr_scene_tree *tree;
	int full;
	struct wl_listener map, unmap, commit, destroy, fullscreen;
};

struct output {
	struct wl_list link;
	struct wlr_output *wlr;
	struct wl_listener frame, request_state, destroy;
};

struct keyboard {
	struct wlr_keyboard *wlr;
	struct wl_listener modifiers, key, destroy;
};

static struct {
	struct wl_display *display;
	struct wlr_backend *backend;
	struct wlr_renderer *renderer;
	struct wlr_allocator *allocator;
	struct wlr_scene *scene;
	struct wlr_scene_output_layout *scene_layout;
	struct wlr_output_layout *layout;
	struct wlr_xdg_shell *xdg_shell;
	struct wlr_cursor *cursor;
	struct wlr_xcursor_manager *xcursor;
	struct wlr_seat *seat;
	struct wl_list toplevels, outputs;
	struct toplevel *focus, *nvim_tl;
	float scale;
	int pw, ph; // last X/root or output size, in pixels
	xcb_connection_t *xcb;
	xcb_window_t xroot;
	uint8_t randr_base; // 0 if no RandR
	char sock[108];
	char nvim_sock[108];
	struct wl_listener new_output, new_toplevel, new_popup, layout_change, new_input,
		motion, motion_abs, button, axis, frame, set_cursor, set_selection;
} S;

static void arrange(void) {
	struct wlr_box b = {0};
	wlr_output_layout_get_box(S.layout, NULL, &b);
	int n = wl_list_length(&S.toplevels), i = 0;
	struct toplevel *t;
	wl_list_for_each(t, &S.toplevels, link) {
		struct wlr_box r = b;
		if (!t->full && n > 1) {
			if (b.width >= b.height) { // master left, stack right
				if (i == 0) r.width = b.width / 2;
				else {
					r.x += b.width / 2; r.width -= b.width / 2;
					r.height = b.height / (n - 1); r.y += (i - 1) * r.height;
				}
			} else { // master top, stack below
				if (i == 0) r.height = b.height / 2;
				else {
					r.y += b.height / 2; r.height -= b.height / 2;
					r.width = b.width / (n - 1); r.x += (i - 1) * r.width;
				}
			}
		}
		i++;
		wlr_scene_node_set_position(&t->tree->node, r.x, r.y);
		wlr_xdg_toplevel_set_fullscreen(t->xdg, t->full);
		// tiled: fill the tile exactly (foot would otherwise snap to whole cells)
		wlr_xdg_toplevel_set_tiled(t->xdg, t->full ? WLR_EDGE_NONE :
			WLR_EDGE_TOP | WLR_EDGE_BOTTOM | WLR_EDGE_LEFT | WLR_EDGE_RIGHT);
		wlr_xdg_toplevel_set_size(t->xdg, r.width, r.height);
	}
}

static void notify_scales(void) {
	struct toplevel *t;
	wl_list_for_each(t, &S.toplevels, link)
		wlr_fractional_scale_v1_notify_scale(t->xdg->base->surface, S.scale);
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

static void launch_nvim_launcher(void) {
	if (S.nvim_sock[0] && access(S.nvim_sock, F_OK) == 0) {
		struct toplevel *target = S.nvim_tl;
		if (!target && !wl_list_empty(&S.toplevels))
			target = wl_container_of(S.toplevels.next, target, link);
		if (target) focus(target);
		if (fork() == 0) {
			signal(SIGCHLD, SIG_DFL);
			setsid();
			execlp("nvim", "nvim", "--server", S.nvim_sock,
				"--remote-expr", "luaeval('require(\"nwc\").launcher()')", (char *)NULL);
			_exit(1);
		}
		return;
	}
	const char *term = getenv("NWC_TERMINAL");
	char cmd[512];
	snprintf(cmd, sizeof cmd, "%s nvim -c 'Nwc launcher'",
		(term && *term) ? term : "foot -o csd.preferred=none");
	spawn(cmd);
}

// ---- keyboard

static void kb_modifiers(struct wl_listener *l, void *data) {
	struct keyboard *k = wl_container_of(l, k, modifiers);
	wlr_seat_set_keyboard(S.seat, k->wlr);
	wlr_seat_keyboard_notify_modifiers(S.seat, &k->wlr->modifiers);
}

static void close_focused(void) {
	if (S.focus) wlr_xdg_toplevel_send_close(S.focus->xdg);
}

static void toggle_full(void) {
	if (!S.focus) return;
	S.focus->full = !S.focus->full;
	arrange();
}

// Alt (and optionally Shift) + key, in any window. Returns 1 if it was ours.
static int alt_key(xkb_keysym_t sym, uint32_t mods) {
	const char *cmd;
	int shift = mods & WLR_MODIFIER_SHIFT;
	if (sym == XKB_KEY_Escape) wl_display_terminate(S.display);
	else if (sym == XKB_KEY_Return) {
		cmd = getenv("NWC_TERMINAL");
		spawn(cmd && *cmd ? cmd : "foot -o csd.preferred=none");
	}
	else if (shift && sym == 'c') close_focused();
	else if (shift) return 0;
	else if (sym == 'j') cycle(1);
	else if (sym == 'k') cycle(-1);
	else if (sym == 'f') toggle_full();
	else if (sym == 'd') {
		cmd = getenv("NWC_LAUNCHER");
		if (cmd && *cmd) spawn(cmd);
		else launch_nvim_launcher();
	}
	else return 0;
	return 1;
}

static void kb_key(struct wl_listener *l, void *data) {
	struct keyboard *k = wl_container_of(l, k, key);
	struct wlr_keyboard_key_event *e = data;
	static unsigned char eaten[32]; // keycodes whose press we took, so the release is dropped too
	unsigned kc = e->keycode & 255;
	if (e->state == WL_KEYBOARD_KEY_STATE_RELEASED && (eaten[kc / 8] & (1 << kc % 8))) {
		eaten[kc / 8] &= ~(1 << kc % 8);
		return;
	}
	uint32_t mods = wlr_keyboard_get_modifiers(k->wlr);
	if (e->state == WL_KEYBOARD_KEY_STATE_PRESSED && (mods & WLR_MODIFIER_ALT) &&
			!(mods & (WLR_MODIFIER_CTRL | WLR_MODIFIER_LOGO))) {
		const xkb_keysym_t *syms;
		int n = xkb_state_key_get_syms(k->wlr->xkb_state, e->keycode + 8, &syms);
		for (int i = 0; i < n; i++)
			if (alt_key(xkb_keysym_to_lower(syms[i]), mods)) {
				eaten[kc / 8] |= 1 << kc % 8;
				return;
			}
	}
	wlr_seat_set_keyboard(S.seat, k->wlr);
	wlr_seat_keyboard_notify_key(S.seat, e->time_msec, e->keycode, e->state);
}

static void kb_destroy(struct wl_listener *l, void *data) {
	struct keyboard *k = wl_container_of(l, k, destroy);
	wl_list_remove(&k->modifiers.link);
	wl_list_remove(&k->key.link);
	wl_list_remove(&k->destroy.link);
	free(k);
}

static void new_input(struct wl_listener *l, void *data) {
	struct wlr_input_device *dev = data;
	if (dev->type == WLR_INPUT_DEVICE_POINTER)
		wlr_cursor_attach_input_device(S.cursor, dev);
	if (dev->type != WLR_INPUT_DEVICE_KEYBOARD) return;
	struct keyboard *k = calloc(1, sizeof *k);
	k->wlr = wlr_keyboard_from_input_device(dev);
	struct xkb_context *ctx = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
	struct xkb_keymap *map = xkb_keymap_new_from_names(ctx, NULL, XKB_KEYMAP_COMPILE_NO_FLAGS);
	wlr_keyboard_set_keymap(k->wlr, map);
	xkb_keymap_unref(map);
	xkb_context_unref(ctx);
	wlr_keyboard_set_repeat_info(k->wlr, 25, 600);
	k->modifiers.notify = kb_modifiers;
	wl_signal_add(&k->wlr->events.modifiers, &k->modifiers);
	k->key.notify = kb_key;
	wl_signal_add(&k->wlr->events.key, &k->key);
	k->destroy.notify = kb_destroy;
	wl_signal_add(&dev->events.destroy, &k->destroy);
	wlr_seat_set_keyboard(S.seat, k->wlr);
}

// ---- pointer: enter/motion/click-to-focus, nothing else

static struct toplevel *toplevel_at(double x, double y, struct wlr_surface **s, double *sx, double *sy) {
	struct wlr_scene_node *node = wlr_scene_node_at(&S.scene->tree.node, x, y, sx, sy);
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
	if (!toplevel_at(S.cursor->x, S.cursor->y, &s, &sx, &sy))
		wlr_cursor_set_xcursor(S.cursor, S.xcursor, "default");
	if (s) {
		wlr_seat_pointer_notify_enter(S.seat, s, sx, sy);
		wlr_seat_pointer_notify_motion(S.seat, time, sx, sy);
	} else wlr_seat_pointer_clear_focus(S.seat);
}

static void on_motion(struct wl_listener *l, void *data) {
	struct wlr_pointer_motion_event *e = data;
	wlr_cursor_move(S.cursor, &e->pointer->base, e->delta_x, e->delta_y);
	motion(e->time_msec);
}

static void on_motion_abs(struct wl_listener *l, void *data) {
	struct wlr_pointer_motion_absolute_event *e = data;
	wlr_cursor_warp_absolute(S.cursor, &e->pointer->base, e->x, e->y);
	motion(e->time_msec);
}

static void on_button(struct wl_listener *l, void *data) {
	struct wlr_pointer_button_event *e = data;
	wlr_seat_pointer_notify_button(S.seat, e->time_msec, e->button, e->state);
	if (e->state != WL_POINTER_BUTTON_STATE_PRESSED) return;
	double sx, sy;
	struct wlr_surface *s = NULL;
	struct toplevel *t = toplevel_at(S.cursor->x, S.cursor->y, &s, &sx, &sy);
	if (t) focus(t);
}

static void on_axis(struct wl_listener *l, void *data) {
	struct wlr_pointer_axis_event *e = data;
	wlr_seat_pointer_notify_axis(S.seat, e->time_msec, e->orientation, e->delta,
		e->delta_discrete, e->source, e->relative_direction);
}

static void on_frame(struct wl_listener *l, void *data) {
	wlr_seat_pointer_notify_frame(S.seat);
}

static void on_set_cursor(struct wl_listener *l, void *data) {
	struct wlr_seat_pointer_request_set_cursor_event *e = data;
	if (S.seat->pointer_state.focused_client == e->seat_client)
		wlr_cursor_set_surface(S.cursor, e->surface, e->hotspot_x, e->hotspot_y);
}

static void on_set_selection(struct wl_listener *l, void *data) {
	struct wlr_seat_request_set_selection_event *e = data;
	wlr_seat_set_selection(S.seat, e->source, e->serial);
}

// ---- windows

static void tl_map(struct wl_listener *l, void *data) {
	struct toplevel *t = wl_container_of(l, t, map);
	wl_list_insert(S.toplevels.prev, &t->link); // append: first window stays master
	focus(t);
	arrange();
}

static void tl_unmap(struct wl_listener *l, void *data) {
	struct toplevel *t = wl_container_of(l, t, unmap);
	wl_list_remove(&t->link);
	if (S.nvim_tl == t) S.nvim_tl = NULL;
	if (S.focus == t) {
		S.focus = NULL;
		if (!wl_list_empty(&S.toplevels))
			focus(wl_container_of(S.toplevels.next, t, link));
		else wlr_seat_keyboard_notify_clear_focus(S.seat);
	}
	arrange();
}

static void tl_commit(struct wl_listener *l, void *data) {
	struct toplevel *t = wl_container_of(l, t, commit);
	wlr_fractional_scale_v1_notify_scale(t->xdg->base->surface, S.scale);
	if (t->xdg->base->initial_commit) wlr_xdg_toplevel_set_size(t->xdg, 0, 0);
}

// fullscreen requests from the client (F11 and the like)
static void tl_fullscreen(struct wl_listener *l, void *data) {
	struct toplevel *t = wl_container_of(l, t, fullscreen);
	t->full = t->xdg->requested.fullscreen;
	arrange();
}

static void tl_destroy(struct wl_listener *l, void *data) {
	struct toplevel *t = wl_container_of(l, t, destroy);
	if (S.nvim_tl == t) S.nvim_tl = NULL;
	wl_list_remove(&t->map.link);
	wl_list_remove(&t->unmap.link);
	wl_list_remove(&t->commit.link);
	wl_list_remove(&t->destroy.link);
	wl_list_remove(&t->fullscreen.link);
	free(t);
}

static void new_toplevel(struct wl_listener *l, void *data) {
	struct wlr_xdg_toplevel *x = data;
	struct toplevel *t = calloc(1, sizeof *t);
	t->xdg = x;
	t->tree = wlr_scene_xdg_surface_create(&S.scene->tree, x->base);
	t->tree->node.data = t;
	x->base->data = t->tree; // popups look this up to attach to the parent
	t->map.notify = tl_map;
	wl_signal_add(&x->base->surface->events.map, &t->map);
	t->unmap.notify = tl_unmap;
	wl_signal_add(&x->base->surface->events.unmap, &t->unmap);
	t->commit.notify = tl_commit;
	wl_signal_add(&x->base->surface->events.commit, &t->commit);
	t->destroy.notify = tl_destroy;
	wl_signal_add(&x->events.destroy, &t->destroy);
	t->fullscreen.notify = tl_fullscreen;
	wl_signal_add(&x->events.request_fullscreen, &t->fullscreen);
}


// ---- popups (menus, context menus, dropdowns)

struct popup {
	struct wlr_xdg_popup *xdg;
	struct wl_listener commit, destroy;
};

static void popup_unconstrain(struct wlr_xdg_popup *xdg) {
	struct wlr_surface *root = xdg->parent;
	struct wlr_xdg_popup *p;
	while ((p = wlr_xdg_popup_try_from_wlr_surface(root)))
		root = p->parent;
	struct wlr_xdg_surface *xs = wlr_xdg_surface_try_from_wlr_surface(root);
	if (!xs || !xs->data) return;
	int lx, ly;
	wlr_scene_node_coords(&((struct wlr_scene_tree *)xs->data)->node, &lx, &ly);
	struct wlr_box layout = {0}, box;
	wlr_output_layout_get_box(S.layout, NULL, &layout);
	box.x = layout.x - lx;
	box.y = layout.y - ly;
	box.width = layout.width;
	box.height = layout.height;
	wlr_xdg_popup_unconstrain_from_box(xdg, &box);
}

static void popup_commit(struct wl_listener *l, void *data) {
	struct popup *p = wl_container_of(l, p, commit);
	wlr_fractional_scale_v1_notify_scale(p->xdg->base->surface, S.scale);
	if (p->xdg->base->initial_commit) {
		popup_unconstrain(p->xdg);
		wlr_xdg_surface_schedule_configure(p->xdg->base);
	}
}

static void popup_destroy(struct wl_listener *l, void *data) {
	struct popup *p = wl_container_of(l, p, destroy);
	wl_list_remove(&p->commit.link);
	wl_list_remove(&p->destroy.link);
	free(p);
}

static void new_popup(struct wl_listener *l, void *data) {
	struct wlr_xdg_popup *xdg = data;
	struct wlr_xdg_surface *parent = wlr_xdg_surface_try_from_wlr_surface(xdg->parent);
	if (!parent || !parent->data) return;
	struct popup *p = calloc(1, sizeof *p);
	p->xdg = xdg;
	xdg->base->data = wlr_scene_xdg_surface_create(parent->data, xdg->base);
	p->commit.notify = popup_commit;
	wl_signal_add(&xdg->base->surface->events.commit, &p->commit);
	p->destroy.notify = popup_destroy;
	wl_signal_add(&xdg->events.destroy, &p->destroy);
}

// ---- outputs

static void out_frame(struct wl_listener *l, void *data) {
	struct output *o = wl_container_of(l, o, frame);
	struct wlr_scene_output *so = wlr_scene_get_scene_output(S.scene, o->wlr);
	struct timespec now;
	wlr_scene_output_commit(so, NULL);
	clock_gettime(CLOCK_MONOTONIC, &now);
	wlr_scene_output_send_frame_done(so, &now);
}

static void out_request_state(struct wl_listener *l, void *data) {
	struct output *o = wl_container_of(l, o, request_state);
	const struct wlr_output_event_request_state *e = data;
	wlr_output_commit_state(o->wlr, e->state);
}

static void out_destroy(struct wl_listener *l, void *data) {
	struct output *o = wl_container_of(l, o, destroy);
	wl_list_remove(&o->frame.link);
	wl_list_remove(&o->request_state.link);
	wl_list_remove(&o->destroy.link);
	wl_list_remove(&o->link);
	free(o);
	if (wl_list_empty(&S.outputs)) wl_display_terminate(S.display); // window closed
}

static float snap_scale(float s) {
	if (s < 1) s = 1;
	if (s > 8) s = 8;
	return (int)(s * 4 + 0.5f) / 4.f;
}

static float scale_from_mm(int px_w, int px_h, int mm_w, int mm_h) {
	if (mm_w <= 0 || mm_h <= 0) return 1;
	float dpi = (px_w * 25.4f / mm_w + px_h * 25.4f / mm_h) / 2;
	return snap_scale(dpi / 96);
}

// recommit every output with S.scale and, on the X11 backend, the root size
static void commit_outputs(void) {
	struct output *o;
	wl_list_for_each(o, &S.outputs, link) {
		struct wlr_output_state st;
		wlr_output_state_init(&st);
		wlr_output_state_set_enabled(&st, true);
		wlr_output_state_set_scale(&st, S.scale);
		if (S.pw > 0 && S.ph > 0)
			wlr_output_state_set_custom_mode(&st, S.pw, S.ph, 0);
		else {
			struct wlr_output_mode *m = wlr_output_preferred_mode(o->wlr);
			if (m) wlr_output_state_set_mode(&st, m);
		}
		wlr_output_commit_state(o->wlr, &st);
		wlr_output_state_finish(&st);
	}
	if (S.xcursor) {
		wlr_xcursor_manager_load(S.xcursor, S.scale);
		wlr_cursor_set_xcursor(S.cursor, S.xcursor, "default");
	}
	notify_scales();
	arrange();
}

static int x_read(int *w, int *h, int *mm_w, int *mm_h) {
	if (!S.xcb) return 0;
	xcb_screen_t *s = xcb_setup_roots_iterator(xcb_get_setup(S.xcb)).data;
	if (!s) return 0;
	*w = s->width_in_pixels;
	*h = s->height_in_pixels;
	if (mm_w) *mm_w = s->width_in_millimeters;
	if (mm_h) *mm_h = s->height_in_millimeters;
	return *w > 0 && *h > 0;
}

static void x_apply_size(int w, int h) {
	if (w <= 0 || h <= 0 || (w == S.pw && h == S.ph)) return;
	S.pw = w;
	S.ph = h;
	wlr_log(WLR_INFO, "nwc: output %dx%d, scale %.2f (logical %dx%d)",
		w, h, S.scale, (int)(w / S.scale), (int)(h / S.scale));
	commit_outputs();
}

static int on_xcb(int fd, uint32_t mask, void *data) {
	(void)fd; (void)mask; (void)data;
	xcb_generic_event_t *ev;
	while ((ev = xcb_poll_for_event(S.xcb))) {
		uint8_t t = ev->response_type & 0x7f;
		int w = 0, h = 0;
		if (S.randr_base && t == S.randr_base + XCB_RANDR_SCREEN_CHANGE_NOTIFY) {
			xcb_randr_screen_change_notify_event_t *e = (void *)ev;
			w = e->width;
			h = e->height;
		} else if (t == XCB_CONFIGURE_NOTIFY) {
			xcb_configure_notify_event_t *e = (void *)ev;
			if (e->window == S.xroot) { w = e->width; h = e->height; }
		}
		free(ev);
		if (w > 0 && h > 0) x_apply_size(w, h);
	}
	if (xcb_connection_has_error(S.xcb))
		wlr_log(WLR_ERROR, "nwc: xcb connection lost");
	return 0;
}

// persistent X connection: initial size + DPI, then RandR / ConfigureNotify
static void x_init(void) {
	if (!getenv("DISPLAY")) return;
	S.xcb = xcb_connect(NULL, NULL);
	if (xcb_connection_has_error(S.xcb)) {
		xcb_disconnect(S.xcb);
		S.xcb = NULL;
		return;
	}
	xcb_screen_t *s = xcb_setup_roots_iterator(xcb_get_setup(S.xcb)).data;
	S.xroot = s->root;
	const xcb_query_extension_reply_t *ext = xcb_get_extension_data(S.xcb, &xcb_randr_id);
	if (ext && ext->present) {
		xcb_randr_query_version_reply_t *v = xcb_randr_query_version_reply(S.xcb,
			xcb_randr_query_version(S.xcb, 1, 3), NULL);
		free(v);
		S.randr_base = ext->first_event;
		xcb_randr_select_input(S.xcb, S.xroot, XCB_RANDR_NOTIFY_MASK_SCREEN_CHANGE);
	}
	uint32_t val = XCB_EVENT_MASK_STRUCTURE_NOTIFY;
	xcb_change_window_attributes(S.xcb, S.xroot, XCB_CW_EVENT_MASK, &val);
	xcb_flush(S.xcb);
	wl_event_loop_add_fd(wl_display_get_event_loop(S.display),
		xcb_get_file_descriptor(S.xcb), WL_EVENT_READABLE, on_xcb, NULL);
}

static void new_output(struct wl_listener *l, void *data) {
	struct wlr_output *wo = data;
	wlr_output_init_render(wo, S.allocator, S.renderer);
	struct wlr_output_state st;
	wlr_output_state_init(&st);
	wlr_output_state_set_enabled(&st, true);
	wlr_output_state_set_scale(&st, S.scale);
	if (S.pw > 0 && S.ph > 0)
		wlr_output_state_set_custom_mode(&st, S.pw, S.ph, 0);
	else {
		struct wlr_output_mode *m = wlr_output_preferred_mode(wo);
		if (m) wlr_output_state_set_mode(&st, m);
	}
	wlr_output_commit_state(wo, &st);
	wlr_output_state_finish(&st);

	struct output *o = calloc(1, sizeof *o);
	o->wlr = wo;
	o->frame.notify = out_frame;
	wl_signal_add(&wo->events.frame, &o->frame);
	o->request_state.notify = out_request_state;
	wl_signal_add(&wo->events.request_state, &o->request_state);
	o->destroy.notify = out_destroy;
	wl_signal_add(&wo->events.destroy, &o->destroy);
	wl_list_insert(&S.outputs, &o->link);
	struct wlr_output_layout_output *lo = wlr_output_layout_add_auto(S.layout, wo);
	wlr_scene_output_layout_add_output(S.scene_layout, lo, wlr_scene_output_create(S.scene, wo));
}

static void layout_change(struct wl_listener *l, void *data) {
	arrange();
}

// ---- control socket: one command per line

static void run(char *line) {
	if (!strcmp(line, "focus next")) cycle(1);
	else if (!strcmp(line, "focus prev")) cycle(-1);
	else if (!strcmp(line, "close")) close_focused();
	else if (!strcmp(line, "fullscreen")) toggle_full();
	else if (!strncmp(line, "exec ", 5)) spawn(line + 5);
	else if (!strncmp(line, "scale ", 6)) {
		float n = snap_scale(strtof(line + 6, NULL));
		if (n != S.scale) {
			S.scale = n;
			wlr_log(WLR_INFO, "nwc: scale %.2f", S.scale);
			commit_outputs();
		}
	}
	else if (!strncmp(line, "nvim ", 5)) {
		snprintf(S.nvim_sock, sizeof S.nvim_sock, "%s", line + 5);
		S.nvim_tl = S.focus ? S.focus :
			(!wl_list_empty(&S.toplevels) ? wl_container_of(S.toplevels.next, (struct toplevel *)0, link) : NULL);
	}
	else if (!strcmp(line, "quit")) wl_display_terminate(S.display);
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
	const char *dir = getenv("XDG_RUNTIME_DIR"), *env = getenv("NWC_SOCK");
	if (env) snprintf(S.sock, sizeof S.sock, "%s", env);
	else snprintf(S.sock, sizeof S.sock, "%s/nwc.sock", dir ? dir : "/tmp");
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

#define ADD(sig, l, fn) ((l).notify = (fn), wl_signal_add(&(sig), &(l)))

int main(int argc, char *argv[]) {
	wlr_log_init(WLR_INFO, NULL);
	char *startup = NULL;
	if (argc == 3 && !strcmp(argv[1], "-s")) startup = argv[2];
	else if (argc != 1) return fprintf(stderr, "usage: nwc [-s command]\n"), 1;
	signal(SIGCHLD, SIG_IGN); // reaped for us; spawn() restores it for children

	S.display = wl_display_create();
	S.backend = wlr_backend_autocreate(wl_display_get_event_loop(S.display), NULL);
	if (!S.backend) return wlr_log(WLR_ERROR, "no backend"), 1;
	S.renderer = wlr_renderer_autocreate(S.backend);
	if (!S.renderer) return wlr_log(WLR_ERROR, "no renderer"), 1;
	wlr_renderer_init_wl_display(S.renderer, S.display);
	S.allocator = wlr_allocator_autocreate(S.backend, S.renderer);
	if (!S.allocator) return wlr_log(WLR_ERROR, "no allocator"), 1;

	wlr_compositor_create(S.display, 5, S.renderer);
	wlr_subcompositor_create(S.display);
	wlr_data_device_manager_create(S.display);
	wlr_viewporter_create(S.display);
	wlr_fractional_scale_manager_v1_create(S.display, 1);

	wl_list_init(&S.outputs);
	x_init();
	int mm_w = 0, mm_h = 0;
	x_read(&S.pw, &S.ph, &mm_w, &mm_h);
	const char *se = getenv("NWC_SCALE");
	if (se && *se) S.scale = snap_scale(strtof(se, NULL));
	else S.scale = scale_from_mm(S.pw, S.ph, mm_w, mm_h);
	wlr_log(WLR_INFO, "nwc: scale %.2f%s", S.scale,
		(se && *se) ? " (NWC_SCALE)" : (mm_w > 0 ? " (from dpi)" : ""));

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
	if (!name) return wlr_log(WLR_ERROR, "no wayland socket (is XDG_RUNTIME_DIR set?)"), 1;
	if (listen_sock() < 0) return wlr_log(WLR_ERROR, "can't listen on %s", S.sock), 1;
	if (!wlr_backend_start(S.backend)) return wlr_log(WLR_ERROR, "backend failed to start"), 1;
	setenv("WAYLAND_DISPLAY", name, 1);
	if (startup) spawn(startup);

	wlr_log(WLR_INFO, "nwc on WAYLAND_DISPLAY=%s, control socket %s", name, S.sock);
	wl_display_run(S.display);

	unlink(S.sock);
	wl_display_destroy_clients(S.display);
	wl_list_remove(&S.new_output.link);
	wl_list_remove(&S.layout_change.link);
	wl_list_remove(&S.new_toplevel.link);
	wl_list_remove(&S.new_popup.link);
	wl_list_remove(&S.motion.link);
	wl_list_remove(&S.motion_abs.link);
	wl_list_remove(&S.button.link);
	wl_list_remove(&S.axis.link);
	wl_list_remove(&S.frame.link);
	wl_list_remove(&S.new_input.link);
	wl_list_remove(&S.set_cursor.link);
	wl_list_remove(&S.set_selection.link);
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
