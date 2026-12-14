# NWC on Termux

[NWC](../nwc/nwc.c) (Neovim Wayland Compositor) is this repo's minimal [wlroots](https://gitlab.freedesktop.org/wlroots/wlroots)
compositor, driven from Neovim (`:Nwc`, `lua/nwc.lua`). On Termux it runs in two
ways, both using the wlroots 0.20.2 package from x11-repo (built with the
`x11` and `termuxgui` backends):

- **Termux:X11** — wlroots' X11 backend. When `DISPLAY` is set, nwc renders into
  an X11 window that the Termux:X11 app puts on the screen. This is the usual
  path on unrooted Android, which has no DRM/KMS for a compositor to drive
  directly.
- **Termux:GUI** — wlroots' `termuxgui` backend, which draws into an Android
  window through the [Termux:GUI](https://github.com/termux/termux-gui) app, with no X server. Needs that app installed.
  Start with `WLR_BACKENDS=tgui nvim -c 'Nwc start'`.

```
Wayland apps ──WAYLAND_DISPLAY──▶ nwc ──X11 backend──▶ Termux:X11 ──▶ screen
Wayland apps ──WAYLAND_DISPLAY──▶ nwc ──termuxgui────▶ Termux:GUI ──▶ screen
```

nwc is deliberately small: xdg-shell windows and popups (so application menus
open), master/stack tiling, click to focus, a Unix-socket control channel, and
a few Alt keys of its own that work in any window (see Keys). Neovim does the rest.
A few things it does not do, so there are no surprises:

- **No layer-shell.** Launchers that require it (fuzzel, wofi, and Termux's rofi
  in Wayland mode) won't appear as an overlay. Use `:Nwc launcher` with a
  launcher that can run as an xdg-shell window, or `termux/rofi-launch` (it
  forces rofi onto X11 when nested in Termux:X11 and still starts the picked
  app as a Wayland client).
- **No compositor-side touch mapping.** Finger input is whatever the backend
  already gives you (Termux:X11's pointer emulation still produces clicks).
- **No decorations and no mouse-drag move/resize.** Windows tile; `Alt+f`
  toggles fullscreen on the focused window.

On a Linux TTY (for example gentoo), skip the Android apps and run
`nwc -s 'foot -o csd.preferred=none nvim'` from the console.

---

## Prerequisites

1. **Termux** (from F-Droid — *not* the outdated Play Store build).
2. For the X11 path: the **Termux:X11 app** from F-Droid or
   [github.com/termux/termux-x11](https://github.com/termux/termux-x11). The
   `termux-x11-nightly` Termux *package* only provides the `termux-x11` launcher
   command; the APK is the actual display server and must be installed separately.
3. For the Termux:GUI path: the **[Termux:GUI](https://github.com/termux/termux-gui) app**, and start with
   `WLR_BACKENDS=tgui` as shown below.

---

## Build & run

```sh
# in Termux
pkg install git
git clone https://github.com/legendarymsr/legenddots ~/legenddots
bash ~/legenddots/termux/setup.sh     # installs deps, builds nwc/
bash ~/legenddots/termux/start        # starts Termux:X11 + nvim -c 'Nwc start'
```

> **`E: Unable to locate package wlroots` / `foot`?** Those live in Termux's
> **x11-repo**, not the default repo — `setup.sh` enables it for you
> (`pkg install x11-repo && pkg update`). Run that first if installing by hand.
>
> **`Unable to locate package wayland` / `wayland-protocols`?** Don't install
> those by name — the package names vary across Termux mirrors. `wlroots`
> *depends* on Wayland, so `pkg install wlroots` pulls the right library (headers
> + `wayland-scanner` included) automatically. If even `wlroots` won't resolve,
> your mirror is stale: run `termux-change-repo`, pick a fresh mirror, then retry.

Then switch to the **Termux:X11 app** to see the compositor. foot opens with
Neovim inside it; `:Nwc` commands and the keys below work from that Neovim.

**Termux:GUI** instead of Termux:X11:

```sh
bash ~/legenddots/termux/setup.sh     # same build
WLR_BACKENDS=tgui nvim -c 'Nwc start'
```

Or by hand on Termux:X11, without `start`:

```sh
make -C ~/legenddots/nwc
termux-x11 :1 &
DISPLAY=:1 nvim -c 'Nwc start'
```

### Keys

The **Alt keys** are handled by nwc itself, so they work from whichever window
has focus and are not passed on to it:

| Key | Action |
|-----|--------|
| `Alt+j` / `Alt+k` | focus next / previous window |
| `Alt+f` | toggle the focused window fullscreen |
| `Alt+Shift+c` | close the focused window |
| `Alt+Return` / `Alt+Shift+Return` | new terminal (`$NWC_TERMINAL`, else `foot -o csd.preferred=none`) |
| `Alt+d` | launcher (`$NWC_LAUNCHER`, else fuzzel) |
| `Alt+Esc` | quit nwc |

On the phone, `Alt` comes from the extra-keys row or a hardware keyboard. `Alt+h`,
`Alt+l` and `Alt+Space` are not taken, so tmux keeps them.

The **Space keys** are sent from Neovim over `$NWC_SOCK` (leader is Space). They
only work while you are typing in Neovim and act on the window that is focused,
which is that Neovim, so `<leader>wf` fullscreens Neovim, not Firefox. Use the Alt
keys for other windows.

| Key | Command | Action |
|-----|---------|--------|
| `<leader>wj` / `<leader>wk` | `:Nwc next` / `:Nwc prev` | focus next / previous window |
| `<leader>wc` | `:Nwc close` | close this Neovim's window |
| `<leader>wf` | `:Nwc full` | toggle this Neovim's window fullscreen |
| `<leader>wt` | `:Nwc term` | new terminal (`$NWC_TERMINAL`, else `foot -o csd.preferred=none`) |
| `<leader>wd` | `:Nwc launcher` | launcher (`$NWC_LAUNCHER`, else fuzzel/wofi/tofi-drun/bemenu-run) |
| `<leader>wq` | `:Nwc stop` | quit the compositor |

Also `:Nwc start [command]|status` and `:NwcSpawn <command>`. From a shell
inside the compositor: `echo 'focus next' | nc -U "$NWC_SOCK"`. Change the
terminal with `NWC_TERMINAL=...`, or the launcher with `NWC_LAUNCHER=...`
(for rofi under Termux:X11, point it at `termux/rofi-launch`).

### Tiling and sizing

The first window is the *master* tile; later windows stack beside it on a
landscape screen, or below it on a portrait one. One window fills the output.
Closing a window reflows the rest. Fullscreen (`Alt+f`, or a client's own
request such as Firefox's `F11`) makes the focused window cover the output.

wlroots' X11 backend would otherwise open a 1024×768 window. nwc reads the real
Termux:X11 screen size over xcb and sets a matching mode, so it fills the
canvas, and it follows later size changes (rotate the phone and it retiles).
On the Termux:GUI path there is no `DISPLAY`, so it uses the backend's
preferred mode.

**Scale.** At scale 1 a 1080p phone makes everything tiny. Start with
`NWC_SCALE=2.5 DISPLAY=:1 nvim -c 'Nwc start'` (or `3` if that's still small),
or run `:Nwc scale 2.5` once it's up. If `NWC_SCALE` isn't set, nwc uses the
X screen's physical size when that's available, otherwise 1.

---

## Editor & tmux (dotfiles on the phone)

The repo is already cloned at `~/legenddots` (the build step above). One script
pulls it and symlinks all the phone configs — no hand-copying individual `ln`
lines, and it **skips any target missing from the clone so you never get a
dangling link**:

```sh
pkg install zsh neovim tmux screen vis git
bash ~/legenddots/termux/dotfiles.sh
```

`dotfiles.sh` links (creating config dirs, backing up any real file in the way):

| repo file | → linked to |
|-----------|-------------|
| `.zshrc` | `~/.zshrc` — zsh config (script removes any existing one, links this, sets zsh default) |
| `init.lua` | `~/.config/nvim/init.lua` — same as desktop (Mason/LSP self-skips on Termux) |
| `tmux.conf` | `~/.config/tmux/tmux.conf` — tmux 3.1+ reads it there |
| `suckless/screen/screenrc` | `~/.screenrc` — home dir, not `~/.config` |
| `suckless/vis/visrc.lua` | `~/.config/vis/visrc.lua` — vis config (Lua, no VimL) |
| `suckless/vis/themes/tokyonight.lua` | `~/.config/vis/themes/tokyonight.lua` — Tokyo Night |
| `suckless/vi/exrc` | `~/.exrc` — POSIX vi baseline (nvi / traditional vi) |
| `termux/colors.properties` | `~/.termux/colors.properties` — Tokyo Night terminal (auto `termux-reload-settings`) |

Re-run it any time to update — it does the `git pull` for you, and because the
links are stable it's idempotent.

**Termux specifics** (handled automatically — `tmux.conf` branches on `$TERMUX_VERSION`):

- **terminfo** — Termux often ships no `tmux-256color` entry, which makes tmux
  refuse to start. The config falls back to `screen-256color` on Termux (always
  present) and keeps `tmux-256color` on the desktop. Truecolor still works via the
  `*:RGB` override.
- **prefix** — `Alt+Space`, same as desktop. Termux's extra-keys row has `Alt`
  (swipe it up if hidden).
- **window keys** — no-prefix `Alt+h`/`Alt+l` cycles tmux windows on Termux too.
  nwc does not take `Alt+h`/`Alt+l`, so those keys reach tmux. The prefix
  (`Alt+Space` then `n` / `p`) still works as well.

To land straight in tmux under nwc, run `tmux` in a `:Nwc term` window, or set
`NWC_TERMINAL='foot -o csd.preferred=none -e tmux'` so every new terminal opens into it.

### Editors on the phone

**vis** — modal (vi keys) + Plan 9 structural regex, configured in **Lua** (no
Vimscript). It's in Termux's main repo, and `dotfiles.sh` links `~/.config/vis/visrc.lua`
plus the Tokyo Night theme:

```sh
pkg install vis
```

**vi baseline** — `dotfiles.sh` also links `~/.exrc` (`suckless/vi/exrc`), the POSIX
`set`s that `nvi` / traditional vi honour when vis isn't around (Termux's `vi` is busybox,
which uses `$EXINIT` rather than `~/.exrc`, so `vis` is the real editor here). `nvim` reads
`init.lua`. **vim was dropped** — Vimscript is a config DSL (see `suckless/README.md`). To
type `vi` for vis: `ln -sfn "$PREFIX/bin/vis" "$PREFIX/bin/vi"`.

---

## GNU Guix in a proot (`guix-proot.sh`)

A reusable Guix host on your phone. Termux can't run Guix natively (no root, no
user namespaces, no `/gnu/store`), so this layers Guix on a **proot-distro**
base (Debian by default) and runs `guix-daemon --disable-chroot`, which is what
proot needs. It's the same Guix that `icecat.sh` uses — set it up once, then
`guix install` anything.

```sh
bash ~/legenddots/termux/guix-proot.sh            # set up the proot + Guix
bash ~/legenddots/termux/guix-proot.sh pull       # update Guix
bash ~/legenddots/termux/guix-proot.sh guix install hello
bash ~/legenddots/termux/guix-proot.sh weather hello   # prebuilt binary available?
bash ~/legenddots/termux/guix-proot.sh login      # a shell inside it
bash ~/legenddots/termux/guix-proot.sh daemon     # (re)start the daemon
bash ~/legenddots/termux/guix-proot.sh doctor     # check the whole setup
```

Start with **`doctor`** if anything's off — it reports guix version, whether the
daemon is up, that the JIT is disabled, and which substitute servers are
authorized.

Base distro via `GUIX_DISTRO` (default `debian`). It's tuned for Termux:

- **Bordeaux substitutes** — it authorizes *both* `ci.guix.gnu.org` and
  `bordeaux.guix.gnu.org` and points the daemon at both. Bordeaux builds far more
  aarch64, so most installs download a binary instead of compiling for hours.
  (A package it still lacks builds from source — check `guix weather PKG` first.)
- **`PROOT_NO_SECCOMP=1`** — proot's seccomp emulation trips Guix daemon syscalls;
  disabling it is slower but much more reliable.
- **No JIT** — `GUILE_JIT_THRESHOLD=-1` for every op (client + daemon); Guile's
  JIT crashes under proot, which is the usual "`guix pull` kills Termux".
- **Daemon tuned for proot** — `--disable-chroot --disable-deduplication` (store
  hardlink dedup misbehaves on proot's VFS), and it *waits for the daemon socket*
  before running, so the first command doesn't race a half-started daemon.
- **Locales** — sets `GUIX_LOCPATH` and installs `glibc-locales` so UTF-8 works
  and Guix stops spamming locale warnings.

Still honest: Guix-in-proot is **fragile** (the daemon only gets proot's fake
root/namespaces). If setup wedges, finish by hand in `guix-proot.sh login`.

### If `guix pull` (or a build) crashes/kills Termux

Two Android things, not Guix bugs:

1. **Phantom-process killer (the usual cause).** Android 12+ silently kills apps
   that spawn many child processes — and proot + guix-daemon + a compile spawn a
   *lot*. Termux just vanishes mid-build.
   - **If your ROM exposes the toggle** (Nothing OS 5 and other recent Android
     builds have **"Disable child process restrictions"** in Developer options;
     GrapheneOS has it per-app) — just flip it. No adb needed. ← easiest.
   - **Otherwise,** disable it over **adb** (from a PC or wireless adb; survives
     reboot), then reboot:
     ```sh
     adb shell "/system/bin/device_config set_sync_disabled_for_tests persistent"
     adb shell "/system/bin/device_config put activity_manager max_phantom_processes 2147483647"
     adb shell settings put global settings_enable_monitor_phantom_procs false
     ```
   This is the single biggest fix.
2. **Guile JIT under proot (the real cause on a RAM-rich phone).** Guile's JIT
   emits machine code / executable mmaps that proot's emulation mishandles, so
   heavy Guile work like `guix pull` crashes (SIGILL/SIGSEGV) and takes Termux
   with it — *not* an out-of-memory thing on a 12/16 GB device. `guix-proot.sh`
   now exports **`GUILE_JIT_THRESHOLD=-1`** for every guix op (client and daemon)
   to turn the JIT off; costs a little speed, buys stability. Combined with
   `PROOT_NO_SECCOMP=1`, that's the pair that keeps proot from dying.
3. **Out-of-memory** (only on low-RAM devices). If you're tight on RAM, cap
   parallelism: `GUIX_CORES=1 GUIX_MAX_JOBS=1 guix-proot.sh pull` (or `… guix
   install PKG`). The script also holds `termux-wake-lock`. On 12 GB+ you won't
   need this.

### "substitutes … 0.0%" on everything, then it crashes

Two things are happening:

1. **You haven't pulled.** The binary-tarball Guix is pinned to an old release
   commit the build farms no longer serve, so *every* package reads `0.0%` and
   Guix falls back to **building from source** — and a source build inside proot
   crashes Termux. Fix: `guix-proot.sh pull` (setup now does this automatically).
   After pulling you're on a recent commit Bordeaux has aarch64 binaries for, and
   installs download instead of building.
2. **Source builds don't really work in proot anyway.** proot can't give the build
   daemon real namespaces, so a big build tends to crash rather than finish. Treat
   this proot as **substitute-only**: install things that have a prebuilt aarch64
   binary (`guix weather PKG` → >0%), and avoid anything that would compile.

**IceCat is the main casualty.** It's a Firefox-class package with essentially no
aarch64 substitute, so it can't be built here — `icecat.sh` now checks `weather`
and refuses rather than crash. For libre browsing on-device use **lynx** or
**w3m** (text, substituted) or Emacs **eww**; a GUI libre browser via Guix-in-proot
isn't realistic on aarch64 today — unless you emulate x86_64 (below).

### Want IceCat anyway? Emulated x86_64 (`guix-proot-x86.sh`)

proot alone runs native (arm64) binaries — it does **not** emulate a CPU. But
`proot -q qemu-x86_64` (QEMU user-mode) runs an **x86_64** rootfs on your arm64
phone, and x86_64 is Guix's best-covered arch, so **IceCat and friends download as
prebuilt binaries — nothing builds, nothing crashes.** The price is emulation:
2–10× slower, and a GUI browser is sluggish.

```sh
bash ~/legenddots/termux/guix-proot-x86.sh                 # qemu + x86_64 rootfs + Guix + pull
bash ~/legenddots/termux/guix-proot-x86.sh weather icecat  # now >0% (x86_64 has it)
bash ~/legenddots/termux/guix-proot-x86.sh guix install icecat
# then, from a terminal INSIDE nwc (termux/start):
bash ~/legenddots/termux/guix-proot-x86.sh run -- icecat
```

It installs `proot-distro` + `qemu-user-x86-64` and uses **proot-distro's built-in
foreign-arch support** (`DISTRO_ARCH=x86_64`) to install an x86_64 Debian under the
alias `debian-x86`, then runs the same JIT-off Guix flow. Using proot-distro (not a
hand-rolled `proot -q`) is what makes it actually run — it extracts the rootfs and
wires the emulator in correctly. Other commands: `login`, `pull`, `authorize`,
`daemon`, `doctor`, `reset`. The native `guix-proot.sh` stays the fast default;
reach for this only when a package has no aarch64 binary.

If QEMU misbehaves, retry with the **Blink** emulator:
`PROOT_DISTRO_X64_EMULATOR=BLINK bash …/guix-proot-x86.sh reset` then run setup
again. (Three emulated layers — qemu/blink + proot + Guix — so `doctor` reports
where it stands.)

Prefer substitutes over `guix pull` where you can — the installer's Guix already
has a package set; you only need to pull to *update* it. `guix weather PKG` first
so you're downloading binaries, not compiling.

## Genuine GNU IceCat via Guix (`icecat.sh`)

A libre desktop browser running inside nwc. **Read this first — it's the
honest situation, not a one-liner anyone can promise:**

- **GNU IceCat has no aarch64 binary.** The FSF ships it x86_64-only; Debian,
  Ubuntu, and Termux don't package it at all.
- **GNU Guix does** package genuine IceCat and supports aarch64 — and Guix's
  `icecat` is the same FSDG-libre browser regardless of the host distro. So the
  genuine-libre browser comes from **Guix**, layered on a proot.
- **Trisquel** would be the ideal fully-libre host, but proot-distro has no
  built-in Trisquel and Trisquel publishes no official arm64 *proot rootfs*. So
  `icecat.sh` defaults to a **Debian** proot as the Guix host (reliable) and lets
  you swap in Trisquel (below). Guix's icecat is genuine libre either way.

```sh
bash ~/legenddots/termux/icecat.sh          # set up proot + Guix + install icecat
# then, from a terminal INSIDE nwc:
bash ~/legenddots/termux/icecat.sh launch    # run IceCat, displayed in nwc
```

### The honest caveats

1. **Guix in a proot is fragile.** Guix's build daemon wants user namespaces /
   root that proot only fakes. `icecat.sh` runs the standard steps (installer,
   `guix-daemon --disable-chroot`, `guix pull`, `guix install icecat`) but can't
   guarantee first-run success. If it fails, finish by hand inside the proot:
   ```sh
   proot-distro login debian
   # start the daemon if it isn't running:
   guix-daemon --build-users-group=guixbuild --disable-chroot &
   guix pull
   guix install icecat
   ```
2. **Usually no aarch64 substitute → it won't install here.** IceCat is a
   Firefox-class build and the farms rarely build it for aarch64, so there's no
   binary to download — and compiling it inside proot crashes Termux. `icecat.sh`
   now runs `guix weather icecat` first and **refuses** if it's 0% (override with
   `ICECAT_FORCE=1`, not recommended). On aarch64 this effectively means IceCat is
   off the table on-device; use lynx/w3m/eww instead.
3. **Software rendering.** IceCat renders through nwc's llvmpipe path —
   usable for reading, not smooth for video.

### Using Trisquel as the host instead

Guix's icecat is already FSDG-libre, but if you want the base distro libre too:
register a Trisquel arm64 rootfs as a proot-distro plugin, then point the script
at it.

```sh
# 1. Write a proot-distro plugin (needs a Trisquel arm64 rootfs tarball URL):
cat > $PREFIX/etc/proot-distro/trisquel.sh <<'PLUGIN'
DISTRO_NAME="Trisquel GNU/Linux-libre"
TARBALL_URL['aarch64']="<url to a trisquel arm64 rootfs .tar.xz>"
TARBALL_SHA256['aarch64']="<sha256>"
PLUGIN
# 2. Use it:
ICECAT_DISTRO=trisquel bash ~/legenddots/termux/icecat.sh
```

Trisquel doesn't publish a ready proot tarball, so you supply one (e.g.
debootstrap Trisquel "aramo" arm64, or repack a Trisquel arm64 image). The Guix +
IceCat steps are identical on top.

### If you just want a working libre browser today (`firefox.sh`)

Guix-from-source-in-a-proot is the purist path and can be a yak-shave. The
reliable free-software browser that works now is Debian's `firefox-esr` (DFSG-free,
though not the IceCat brand) — it ships a prebuilt aarch64 binary and installs in
one apt command. `firefox.sh` does the whole thing (Debian proot + install), and
its `launch` subcommand runs it as a Wayland client in nwc, exactly like
`icecat.sh`:

```sh
bash ~/legenddots/termux/firefox.sh          # set up Debian proot + firefox-esr
# then, from a terminal INSIDE nwc:
bash ~/legenddots/termux/firefox.sh launch    # run Firefox ESR, displayed in nwc
```

Setup also drops a **`firefox-esr` command** into Termux's `$PREFIX/bin`, so it
shows up in **rofi** (`:Nwc launcher` / `<leader>wd`, or `termux/rofi-launch`)
and the fzf `launcher` — picking it runs `firefox.sh launch`. From a terminal
inside nwc you can also just type `firefox-esr`. (Termux has no native Firefox
package; this command is only that wrapper. Remove it with
`rm "$PREFIX/bin/firefox-esr"`.)

Override the base distro with `FIREFOX_DISTRO=...` if you keep firefox-esr in a
different proot. Same software-rendering caveat as IceCat: fine for reading, not
for video.


## The wlroots-version caveat (important)

**wlroots does not promise a stable API** — struct fields and function
signatures change between minor releases. `nwc/nwc.c` targets the **wlroots 0.20**
API, which is what Termux's x11-repo ships (0.20.2, with `x11` and `termuxgui`
backends). Check what you have:

```sh
pkg show wlroots | grep -i version
pkg-config --modversion wlroots-0.20 2>/dev/null || pkg-config --list-all | grep wlroots
```

- **0.20** → builds as-is.
- Anything else → the *source* may need small edits (a renamed field, a changed
  function arg). The compiler errors point straight at them; the upstream
  `tinywl.c` for your exact version is the reference to diff against
  ([wlroots tinywl](https://gitlab.freedesktop.org/wlroots/wlroots/-/tree/master/tinywl)).

---

## Files

| File | What |
|------|------|
| `../nwc/nwc.c` | the compositor (xdg-shell, popups, tiling, control socket) |
| `../nwc/Makefile` | builds against wlroots 0.20 |
| `../lua/nwc.lua` | `:Nwc` — Neovim talks to the compositor over the socket |
| `setup.sh` | installs Termux deps and builds `nwc/` |
| `start` | launches Termux:X11 and runs `nvim -c 'Nwc start'` nested in it |
| `launcher` | fzf-in-foot fallback for `:Nwc launcher` |
| `rofi-launch` | rofi helper that avoids layer-shell when nested in Termux:X11 |
| `icecat.sh` | sets up a proot + GNU Guix and installs genuine GNU IceCat (`launch` runs it in nwc) |
| `firefox.sh` | sets up a Debian proot and installs Firefox ESR (`launch` runs it in nwc) |
