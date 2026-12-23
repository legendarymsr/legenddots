# legenddots

Personal dotfiles for NixOS, Guix, and Arch Linux. Theme: **Tokyo Night** throughout.

---

## Browsers

| Config | Browser |
|--------|---------|
| NixOS | `brave-origin` (Brave Origin nightly, from [brave-origin-nix](https://github.com/legendarymsr/brave-origin-nix)) |
| Guix | `icecat` (GNU, fully libre) |
| Arch rices | `brave-origin-nightly-bin` (AUR), installed by each `install.sh` |
| Gentoo phone chroot | `dillo` (FLTK, no JS) under niri via xwayland-satellite, `dillo/` |

---

## Structure

```
legenddots/
├── flake.nix                  NixOS flake entry
├── system.nix                 NixOS system config (users, security, services, kernel)
├── configuration.nix          NixOS stub
├── home.nix                   Home-manager entry
├── home/
│   ├── packages.nix           Package list
│   └── nixvim.nix             Neovim via NixVim
│
├── guix/                      Guix system + home (ratpoison + slock + st, Tokyo Night)
│   ├── README.md              Guix-specific notes
│   ├── config.scm             Guix system config
│   ├── home-configuration.scm Guix home config (zsh, emacs, dotfiles)
│   └── ratpoisonrc            Ratpoison WM config
│
├── suckless/                  suckless config.h files (compile-time), Tokyo Night
│   ├── README.md              deps per distro (gentoo/nixos/arch/lfs/guix) + build
│   ├── flake.nix              Nix flake: builds each tool with our config.h
│   ├── home.nix               home-manager module (legend.suckless.enable)
│   ├── default.nix            shared Nix package set (flake + home.nix import it)
│   ├── config.scm             Guix manifest / system packages
│   ├── home-configuration.scm Guix Home config
│   ├── st/config.h            terminal (trimmed: no F13+/keypad/mouse)
│   ├── slock/config.h         screen locker
│   ├── dmenu/config.h         launcher
│   ├── dwm/config.h           X11 tiling WM (Super, hjkl)
│   ├── dwl/config.h           Wayland tiling WM (Super, foot + fuzzel)
│   ├── surf/config.h          WebKit browser
│   ├── screen/screenrc        GNU Screen — runtime dotfile → ~/.screenrc
│   └── vim/vimrc              minimal vim config → ~/.vimrc
│
├── c/                         hand-written C tools — no deps, just cc + Makefile
│   ├── README.md              build / run / install + usage docs
│   ├── Makefile               `make`; `doas make install`
│   ├── fetch.c                'fetch-c' — the manifesto, in C (sibling of fetch.rs)
│   ├── legendstatus.c         status line for dwm/dwl (battery/disk/mem/load/temp/clock)
│   ├── legendpass.c           secure password generator (/dev/urandom, unbiased)
│   ├── legendtimer.c          terminal countdown timer with a bell
│   ├── legendtodo.c           plain-text todo list (~/.legendtodo)
│   ├── legendxd.c             hexdump -C-style hex viewer
│   ├── legendserve.c          minimal static HTTP file server (localhost default)
│   ├── legendcolors.c         terminal palette tester (16/256/truecolor)
│   ├── legendcal.c            cal-style month calendar
│   ├── legendbar.c            unicode sparkline from numbers
│   ├── legendpick.c           random line picker (/dev/urandom, reservoir)
│   └── legendfreq.c           frequency count of stdin lines, with bars
├── fetch.rs                   'fetch' — the manifesto spite binary, in Rust
│
├── init.lua                   Neovim config (built-in vim.pack; yazi.nvim file manager)
├── lua/fetch.lua              :Fetch — Neovim sysinfo float
├── lua/launcher.lua           :Launcher — Telescope $PATH launcher (Neovim, NX11WM, NWC)
├── lua/videdit.lua            :VidEdit — plain-text video timelines (ffmpeg + mpv)
├── lua/nx11wm.lua             :Nx11wm — NX11WM (Neovim X11 Window Manager)
├── lua/nwc.lua                :Nwc — NWC (Neovim Wayland Compositor)
├── init.el                    Emacs config
├── alacritty.toml             Terminal (Tokyo Night, 95% opacity)
├── tmux.conf                  tmux (Tokyo Night, vi-mode, hjkl — mirrors nvim)
├── fastfetch/config.jsonc     fastfetch (Tokyo Night) — libre: /etc/xdg, blfs: ~/.config
│
├── niri/                      Niri rice (Wayland)
│   ├── config.kdl
│   ├── waybar/
│   ├── fuzzel/
│   ├── dunst/
│   ├── swaylock/
│   └── install.sh
│
├── i3/                        i3 rice (X11)
│   ├── config
│   ├── picom.conf
│   ├── polybar/
│   ├── rofi/
│   └── install.sh
│
└── hyprland/                  Hyprland rice (Wayland)
    ├── hyprland.lua           main config (Lua — Hyprland's current config format)
    ├── hl.meta.lua            lua_ls type stub for the hl.* API (editor only)
    ├── hyprpaper.conf
    ├── hyprlock.conf
    ├── waybar/
    └── install.sh
```

---

## Gentoo phone chroot

The Gentoo arm64 chroot on the phone clones this repo to `~/legenddots` and runs
`gentoo/chroot/dotfiles.sh`, which symlinks `init.lua`, `tmux.conf` (to both
`~/.config/tmux/tmux.conf` and `~/.tmux.conf`), `foot/foot.ini`, `niri/fuzzel`,
`fastfetch` and `dillo/` (`dillorc` + vi-ish `keysrc`, into `~/.dillo`). Safe to re-run.
niri's own config stays generated on the phone, since it runs nested.

---

## Manifesto

Your editor should not phone home. Your OS should not require a Microsoft account. Your tools should not need 40GB of RAM to open a text file.

Every package here is auditable. Every config is version controlled. Nothing runs that wasn't explicitly put there.

- Proprietary software is a liability, not a feature.
- If you can't read the source, you don't own the tool.
- Reproducibility is a security property.
- Bloat is attack surface.

The manifesto page lives in `manifesto/`. Serve it with the C tool —
`legendserve manifesto` — and open <http://127.0.0.1:8000/> (or just open
`manifesto/index.html` in a browser directly). No Python required.

---

## C tools

`c/` holds small, dependency-free C programs — "Reject Electron. Return to C."
made literal. No runtime, no framework, no build system inside a build system;
just `cc` and a `Makefile`.

- **`fetch-c`** — the manifesto in C: prints the manifesto lines and
  neofetch-style system info read from `/proc` and `uname(2)`. The C sibling
  of the Rust `fetch` (`fetch.rs`); both are kept.
- **`legendstatus`** — a status line for dwm/dwl (battery, disk, memory, load,
  temperature, clock), read straight from `/proc` and `/sys`.
- **`legendpass`** — a secure password generator: `/dev/urandom` + unbiased
  rejection sampling (never `rand()`), with length/count/symbol/no-ambiguous
  options and an optional GnuPG-encrypted store (`-S`/`-g`/`-L`, like `pass`).
- **`legendtimer`** — a terminal countdown timer (`legendtimer 25m focus`)
  with a live line and a bell when time's up.
- **`legendtodo`** — a plain-text todo list (`add`/`done`/`rm`/`clear`) backed
  by `~/.legendtodo` — greppable, hand-editable, no database.
- **`legendxd`** — a `hexdump -C`-style hex viewer for files or stdin.
- **`legendserve`** — a minimal static HTTP file server (`python -m
  http.server` in C): localhost by default, directory listings, path-traversal
  protection.
- **`legendcolors`** — a terminal palette tester (16-color, 256-color cube,
  truecolor gradient) for tuning the Tokyo Night theme.
- **`legendcal`** — a `cal`-style month calendar with today highlighted.
- **`legendbar`** — a Unicode sparkline from numbers on args or stdin.
- **`legendpick`** — pick random item(s) from args or stdin (`/dev/urandom`,
  unbiased; like `shuf`).
- **`legendfreq`** — frequency count of items from args or stdin, bar per entry.

**Build and run** without installing anything:

```bash
cd c
make                 # builds ./fetch-c and ./legendstatus
./fetch-c            # run the manifesto fetch
./legendstatus -1    # print one status line; -n N loops every N seconds
```

**Install** to `/usr/local/bin` so both are on your `PATH`:

```bash
doas make -C c install                      # system-wide
make -C c PREFIX="$HOME/.local" install     # or per-user, no root
```

The Rust `fetch` builds separately with `rustc fetch.rs -o fetch`; both
`Bootstrap.sh` and `EndeavourRecovery.sh` compile the Rust and C versions
together on a fresh deploy. See `c/README.md` for wiring `legendstatus` into
a dwm root-name loop or a dwl/dwlb stdin bar.

---

## NixOS

The NixOS setup is a fully declarative desktop. Everything — packages, services, users, kernel params, Neovim config — is described in Nix files and reproducible from scratch with one command. Nothing is installed imperatively; if it's not in the config, it doesn't exist on the system.

- **WM**: Hyprland (Wayland) — animated, gesture-friendly, good hardware acceleration
- **Editor**: Neovim via NixVim (declarative Lua config managed by home-manager)
- **Shell**: Zsh with starship prompt
- **Bar**: Waybar
- **Launcher**: Fuzzel
- **Notifications**: Dunst
- **Lock**: Hyprlock
- **Theme**: Tokyo Night throughout

```bash
sudo nixos-rebuild switch --flake github:legendarymsr/legenddots#legend-box --no-write-lock-file --refresh
```

Home-manager is integrated into the flake. NixVim handles Neovim declaratively — plugins, LSPs, and keymaps are all in `home/nixvim.nix`, no manual `:PackerSync` or `:Mason` needed.

---

## Live ISOs (legacy BIOS + UEFI)

Both main setups build into hybrid live ISOs that boot on **legacy BIOS** and
**UEFI**, from a DVD or `dd`'d to a USB stick. Log in as `legend` / `legend`.

```bash
# NixOS (Hyprland + Brave Origin, = legend-box). isolinux for BIOS, GRUB for UEFI.
nix build .#legend-iso            # same as .#nixosConfigurations.legend-iso.config.system.build.isoImage
ls result/iso/legenddots-nixos.iso

# Guix (ratpoison + st/slock/dmenu + IceCat). grub-mkrescue: GRUB i386-pc + EFI.
guix system image -t iso9660 guix/iso.scm
```

Suckless ISOs (dwm + st/dmenu/slock/dwl/surf, autologin into dwm):

```bash
nix build .#suckless-iso                        # suckless/iso.nix
guix system image -t iso9660 suckless/iso.scm   # loads suckless/config.scm
```

The NixOS live ISO autologins `legend` straight into Hyprland (greetd +
`start-hyprland`, no GNOME/GDM). `hosts/iso/default.nix` and `guix/iso.scm` reuse the real configs and only swap
out the disk layout and bootloader. Write to USB with
`sudo dd if=<iso> of=/dev/sdX bs=4M status=progress oflag=sync`.
Prebuilt: [main ISOs](https://github.com/legendarymsr/legenddots/releases/tag/isos-2026-10-13),
[suckless ISOs](https://github.com/legendarymsr/legenddots/releases/tag/isos-suckless-2026-10-13).
Each ISO is one `.zip`: `unzip X.iso.zip && sha256sum -c X.iso.sha256`. The main
Guix ISO (it includes legend's Guix Home: IceCat, Emacs, tools) is a split zip
(`.zip` + `.z01`): `zip -s 0 legenddots-guix.iso.zip --out full.zip && unzip full.zip`.
On the NixOS live ISO, Super+B opens lynx (the installed legend-box gets Brave Origin).

The live ISOs are lightweight (a working Hyprland or dwm session only). Install
the full config from git + the binary cache with:

```bash
sudo legenddots-install legend-box /dev/sdX   # wipes sdX (UEFI: ESP+root, BIOS: bios_grub+root)
sudo legenddots-install suckless              # or: mount root at /mnt (+ ESP at /mnt/boot) yourself first
```

It clones this repo to `/etc/nixos/legenddots`, writes
`hosts/<host>/hardware-configuration.nix` (GRUB on legacy BIOS, systemd-boot on
UEFI), runs `nixos-install --flake`, then asks for legend's password. Defined in
`modules/nixos/legenddots-install.nix`; hosts: `legend-box`, `suckless`
(`hosts/suckless`), `nixosbtw`.

Tagging `iso-v*` runs `.github/workflows/isos.yml`, which builds both and
attaches them to a GitHub release.

---

## Guix

The Guix setup is the most minimal and principled of the three. GNU Guix enforces libre software by policy — no proprietary blobs, no non-free firmware, no nonfree package channels by default. The entire system is reproducible and rollback-able, similar to NixOS but with Scheme (Guile) instead of Nix expressions.

- **WM**: Ratpoison — a keyboard-driven, zero-chrome tiling WM. No taskbar, no decorations, no mouse needed. Every window is fullscreen or split. All commands go through a prefix key (`C-t`), like Tmux for your desktop.
- **Editor**: Emacs — configured in `init.el`, treated as the primary environment (shell, file manager, git UI, etc.)
- **Browser**: Icecat — GNU's fully libre Firefox fork, no telemetry, no proprietary codecs
- **Shell**: Zsh
- **Lock**: slock (suckless, zero UI — screen goes black, type password)
- **Security**: Hardened kernel args, nftables firewall, fail2ban, noexec mounts on `/tmp` and `/run`
- **Theme**: Tokyo Night (Emacs theme, terminal colors)

```bash
# System
guix system reconfigure guix/config.scm

# Home
guix home reconfigure guix/home-configuration.scm
```

Ratpoison is configured entirely through `~/.ratpoisonrc` (managed by Guix home). The Emacs config in `init.el` is standalone — no package manager bootstrapping, packages are declared in the Guix home config.

---

## Arch Rice

Three self-contained Arch rices sharing the same theme and keybind philosophy. Each lives in its own directory with an `install.sh` that symlinks configs and backs up anything already in place. Requires `paru` or `yay` for AUR packages.

### Niri (Wayland)

A scrollable-tiling Wayland compositor. Windows tile horizontally into an infinite scrolling canvas — no fixed workspaces, just scroll left and right through open windows. Feels like a spatial desktop.

- **Bar**: Waybar
- **Launcher**: Fuzzel
- **Notifications**: Dunst
- **Lock**: Swaylock

```bash
bash niri/install.sh
```

Requires `waybar-git` from AUR (for niri-specific workspace support).

### i3 (X11)

Classic manual tiling on X11. Splits windows horizontally or vertically on demand, fully keyboard-driven. The most stable and widely supported of the three — runs on any hardware, any GPU driver.

- **Bar**: Polybar
- **Launcher**: Rofi
- **Compositor**: Picom (blur, transparency, shadows)
- **Theme**: Tokyo Night via Xresources + Rofi theme

```bash
bash i3/install.sh
```

### Hyprland (Wayland)

Animated dynamic tiling on Wayland. Windows tile automatically with smooth animations and workspace transitions. Supports gestures, per-window rules, and blur/shadow effects natively.

- **Bar**: Waybar
- **Launcher**: Fuzzel (via Hyprland exec)
- **Lock**: Hyprlock
- **Wallpaper**: Hyprpaper

```bash
bash hyprland/install.sh
```

Install scripts symlink configs and back up any existing ones.

### Arch system hardening

The shared Arch hardening script installs nftables, AppArmor, and audit,
applies conservative sysctls, and enables default-deny inbound firewall rules.
It backs up existing policy files before replacing them.

```bash
bash scripts/harden-arch.sh --apply
bash scripts/harden-arch.sh --verify
```

The nftables policy drops all new inbound traffic, including SSH. Add only a
documented service allow rule if remote access is required, then reboot and
verify AppArmor after adding `apparmor=1 lsm=landlock,lockdown,yama,integrity,apparmor`
to the bootloader parameters.

---

## Neovim

Config lives in `init.lua` (built-in `vim.pack`, Neovim 0.12+; no external plugin manager needed — update plugins with `:lua vim.pack.update()`) and `modules/home/nixvim.nix` (NixVim declarative).
`:Fetch` opens a fastfetch-style float with a config summary (`lua/fetch.lua`; `q` or `Esc` closes it).
`:Launcher` (`<leader>l`) opens a dmenu_run-style Telescope picker (`lua/launcher.lua`) over `$PATH` executables. The chosen program opens in a separate terminal: a new Termux session on Termux (needs `allow-external-apps = true` in `~/.termux/termux.properties`), or a new desktop terminal window (`$TERMINAL`, else `foot` on Wayland / `st` on X11, then other common terminals). On a bare TTY it opens in a new Neovim tab. When the program exits, its output stays up until you press Enter. Pass a command directly with `:Launcher htop`, or type a full command with arguments in the prompt and press Enter.

`:VidEdit [file]` (or any `*.ved` file) turns a buffer into a plain-text video timeline (`lua/videdit.lua`, needs `ffmpeg`, `ffprobe`, `mpv`). One clip per line, `#` comments, paths relative to the timeline:

```
# path [start-end] [speed=1.5] [mute] [vol=0.5] [text="caption"]
intro.mp4 00:00-00:05
"my clip.mp4" 12.5-20 speed=1.5 text="sped up"
outro.mp4 -10 mute
```

`<leader>vp` / `:VidPreview` plays the current line in `mpv` (in a terminal tab with `--vo=tct` when there is no display), `<leader>va` / `:VidPreviewAll` plays the whole timeline instantly via `edl://`, `<leader>vr` / `:VidRender [out.mp4]` renders it with `ffmpeg` in the background (720p30, clips without audio get silence), and `<leader>vi` / `:VidInfo` shows the clip's duration, resolution, fps and codecs.

### Neovim as an X11 window manager (`:Nx11wm`)

NX11WM (Neovim X11 Window Manager) lives in `lua/nx11wm.lua`. It turns Neovim
into a tiling X11 window manager, written in Lua against Xlib through LuaJIT's
FFI. No compiled helper: Neovim itself is the WM. It runs in a terminal
window, makes that window the master tile, and tiles everything else you open
around it. It only loads on `:Nx11wm`, so a normal Neovim without X never
touches it.

Termux (native, not proot), with the Termux:X11 app installed:

```sh
pkg install x11-repo && pkg install termux-x11-nightly libx11 st ttf-jetbrains-mono ttf-nerd-fonts-symbols
bash ~/legenddots/termux/dotfiles.sh   # links init.lua, lua/, .zshrc, ~/.termux/colors.properties
termux-x11 :1 -xstartup "st -f 'JetBrains Mono:pixelsize=14:antialias=true:autohint=true' -e nvim -c 'Nx11wm start'"
```

Then switch to the Termux:X11 app.

**st theming.** Termux's `st` is stock suckless st (no Xresources patch,
`config.h` = upstream defaults asking for Liberation Mono, which Termux
doesn't ship), so `xrdb` can't configure it. Instead: the font is passed with
`st -f` (above, and on every st that `Alt+Shift+Return` opens; change it with
`require("nx11wm").setup({ st_font = "JetBrains Mono:pixelsize=18" })`), and the
Tokyo Night colours come from `~/.termux/colors.properties` as escape codes
st understands (OSC 4/10/11/12): `.zshrc` sends them for every shell in st,
and `:Nx11wm start` sends them to Neovim's own st. Same palette as the Termux
app, one file. On a desktop X session with no other
WM, `xterm -e nvim -c 'Nx11wm start'` from your `.xinitrc` does the same.

Keys (modifier = `Alt`; Super with `require("nx11wm").setup({ mod = "Mod4" })`
before `:Nx11wm start`). They're grabbed on the X root, so they work from any
window, including Neovim's own:

| Key | Action |
|-----|--------|
| `Alt+Shift+Return` | new terminal (`$NX11WM_TERMINAL`, else st with the font above, aterm, xterm, …) |
| `Alt+d` | built-in Neovim fuzzy-finder launcher (`$NX11WM_LAUNCHER` overrides) |
| `Alt+j` / `Alt+k` | focus next / previous window |
| `Alt+Shift+j` / `Alt+Shift+k` | move window down / up the stack |
| `Alt+Return` | swap focused window with the master |
| `Alt+h` / `Alt+l` | shrink / grow the master area |
| `Alt+Space` | cycle layout: tile → bstack → monocle |
| `Alt+Shift+f` | toggle floating |
| `Alt+Shift+c` | close window (asks politely, kills if it ignores WM_DELETE) |
| `Alt+n` | jump back to the Neovim tile |
| `Alt+1`…`9` / `Alt+Shift+1`…`9` | view workspace / send window to it |
| `Alt+Shift+e` | stop the WM (windows stay open) |

Tapping or clicking a window also focuses it. Commands: `:Nx11wm start|stop|status`,
`:Nx11wm next|prev|zoom|close|float|nvim|grow|shrink`, `:Nx11wm layout [tile|bstack|monocle]`,
`:Nx11wm view N`, `:Nx11wm send N`, `:Nx11wm term`, `:Nx11wm launcher`, `:Nx11wmSpawn <command>`.

A portrait screen starts in `bstack` (master on top), a landscape one in
`tile` (master on the left); rotating re-tiles. Dialogs float centred.
Quitting Neovim ends the WM; the other windows keep running untiled.

### Neovim as a Wayland compositor (`:Nwc`)

NWC (Neovim Wayland Compositor) lives entirely in `lua/nwc.lua`: the C source is
embedded there and `:Nwc start` compiles it once into `~/.cache/nwc/nwc-<hash>`
(`:Nwc build` forces a rebuild). It is a minimal wlroots
compositor (under 600 lines of C, trimmed down from wlroots' *tinywl*): xdg-shell windows and popups (menus), master/stack
tiling, click to focus, clipboard, no decorations, no mouse grabs. It has a handful of
Alt keys of its own that work in any window (below); Neovim does the rest. The compositor listens on
a Unix socket (`$NWC_SOCK`, default `$XDG_RUNTIME_DIR/nwc.sock`, mode 0600) and
`lua/nwc.lua` sends it one-line commands. Like `:Nx11wm`, nothing loads until you
call `:Nwc`.

Termux (native), with the Termux:X11 app. nwc opens as a window inside it:

```sh
pkg install x11-repo && pkg install wlroots clang make pkg-config wayland-protocols foot termux-x11-nightly
bash ~/legenddots/termux/dotfiles.sh   # links init.lua and lua/
termux-x11 :1 &
DISPLAY=:1 nvim -c 'Nwc start'
```

Or `bash ~/legenddots/termux/start`, which starts Termux:X11 and that Neovim
for you. Then switch to the Termux:X11 app: foot opens with a second Neovim
inside it, and every `:Nwc` command or key below works from that one (the first
stays in Termux and works too).

Termux:GUI, with no X server (needs the [Termux:GUI](https://github.com/termux/termux-gui) app; Termux's wlroots 0.20.2
ships a `termuxgui` backend):

```sh
WLR_BACKENDS=tgui nvim -c 'Nwc start'
```

On a Gentoo TTY run the built binary straight (`:Nwc build` prints its path):
`~/.cache/nwc/nwc-<hash> -s 'foot -o csd.preferred=none nvim'`.

Keys. The **Alt keys** are caught by the compositor itself, so they work from
whichever window has focus (Firefox, foot, anything) and are not passed on to that
window:

| Key | Action |
|-----|--------|
| `Alt+j` / `Alt+k` | focus next / previous window |
| `Alt+f` | toggle the focused window fullscreen |
| `Alt+Shift+c` | close the focused window |
| `Alt+Return` / `Alt+Shift+Return` | new terminal (`$NWC_TERMINAL`, else `foot -o csd.preferred=none`) |
| `Alt+d` | opens the launcher in its own window: a bare Neovim (no `init.lua`, only Telescope) that closes on pick or cancel (`$NWC_LAUNCHER` overrides) |
| `Alt+Esc` | quit the compositor |

`Alt+h`, `Alt+l` and `Alt+Space` are deliberately left alone: tmux uses them
(window cycling and the prefix), and they reach the focused window as usual.
`:Nwc start` passes the terminal and launcher it picked to the compositor.

The **Space keys** are Neovim maps (normal mode, from any Neovim that can see
`$NWC_SOCK`). They only work while you are typing in Neovim, and they act on the
window that is focused at that moment, which is that Neovim, so `<leader>wf`
fullscreens Neovim itself. To fullscreen, close or switch to some other window
use the Alt keys above.

| Key | Command | Action |
|-----|---------|--------|
| `<leader>wj` / `<leader>wk` | `:Nwc next` / `:Nwc prev` | focus next / previous window |
| `<leader>wc` | `:Nwc close` | close this Neovim's window |
| `<leader>wf` | `:Nwc full` | toggle this Neovim's window fullscreen |
| `<leader>wt` | `:Nwc term` | new terminal (`$NWC_TERMINAL`, else `foot -o csd.preferred=none`) |
| `<leader>wd` | `:Nwc launcher` | built-in Neovim fuzzy-finder launcher (`$NWC_LAUNCHER` overrides) |
| `<leader>wq` | `:Nwc stop` | quit the compositor |

Also `:Nwc start [command]|status`, `:Nwc scale <n>`, and `:NwcSpawn <command>`.
From Lua: `require("nwc").send("focus next")`. From a shell inside the
compositor: `echo 'focus next' | nc -U "$NWC_SOCK"`. The socket takes one
command per line: `focus next`, `focus prev`, `close`, `fullscreen`,
`exec <command>`, `scale <n>`, `nvim <sock>`, `quit`.

**Scale.** On a phone everything looks tiny at scale 1. Set `NWC_SCALE` before
starting (try `2.5` on a ~1080p panel, or `3` if that's still small), or run
`:Nwc scale 2.5` afterwards. If you don't set it, nwc uses the X screen's
physical size (dpi/96, rounded to a quarter) when that's available, otherwise 1.
`require("nwc").setup({ scale = 2.5 })` before `:Nwc start` does the same.

**Rotation.** On the X11 backend (Termux:X11) nwc watches the root window for
size changes (RandR / ConfigureNotify) and retile. Flip the phone to landscape
and the master tile moves to the left; flip back and it goes to the top.

The first window is the master tile; the rest stack beside it (landscape) or
below it (portrait). Closing the compositor's window ends it.

### LSP

Seven language servers, installed automatically via Mason on first launch:

| Server | Language |
|--------|----------|
| `lua_ls` | Lua |
| `pyright` | Python |
| `bashls` | Bash / sh |
| `nixd` | Nix |
| `rust_analyzer` | Rust |
| `zls` | Zig |
| `clangd` | C / C++ |

Uses Neovim's built-in LSP client (0.11+): `nvim-lspconfig` supplies the per-server definitions (cmd/filetypes/root markers) that `vim.lsp.enable` consumes, Mason installs the binaries, and mason-lspconfig bridges the two.

#### Keybinds (normal mode, buffer-local on attach)

| Key | Action |
|-----|--------|
| `gd` | Go to definition |
| `gr` | References |
| `gi` | Go to implementation |
| `K` | Hover docs |
| `<leader>rn` | Rename symbol |
| `<leader>ca` | Code action |
| `<leader>dd` | Diagnostics float |
| `[d` / `]d` | Prev / next diagnostic |
| `<leader>dl` | Diagnostics list (Telescope) |

#### Diagnostics

Inline virtual text with `●` prefix, underlines, and a rounded floating window showing the source. Sorted by severity. Does not update in insert mode.

#### Completion

nvim-cmp with sources: LSP → LuaSnip snippets → buffer words.

| Key | Action |
|-----|--------|
| `Tab` / `S-Tab` | Next / prev item (or expand/jump snippet) |
| `Enter` | Confirm selection |
| `Ctrl+Space` | Force completion |

---

## Terminal

`alacritty.toml` — Tokyo Night, JetBrainsMono Nerd Font, 95% opacity.

---

## tmux

Terminal multiplexing that mirrors the Neovim setup — same **Tokyo Night** palette, `hjkl` navigation, and vi copy-mode. Config in `tmux.conf` (symlinked to `~/.config/tmux/tmux.conf`; tmux 3.1+ reads it there, no `~/.tmux.conf` needed).

| Key | Action |
|-----|--------|
| `Alt+Space` | Prefix (echoes nvim's Space leader) |
| `prefix s` / `prefix v` | Split horizontal / vertical (vim mnemonics), in the current pane's dir |
| `prefix h/j/k/l` | Focus pane (like nvim window moves) |
| `prefix H/J/K/L` | Resize pane (repeatable) |
| `Alt+h` / `Alt+l` | Prev / next window (no prefix) |
| `prefix Enter` | Copy mode — then `v` select, `y` yank |
| `prefix r` | Reload config |

On niri, **`Super+F`** launches `alacritty -e tmux new-session -- nvim -c Yazi`, dropping you straight into the [yazi](https://github.com/sxyazi/yazi) file manager (via `yazi.nvim`) inside a fresh tmux session — split off more panes around it as needed. The `--` stops tmux from swallowing nvim's `-c` flag.

> **Gentoo note:** `yazi` isn't in the main tree — it's `app-misc/yazi` in the **GURU** overlay (already enabled by `gentoo/setup`). `tmux` is `app-misc/tmux` in the main tree. Both are installed by the setup script.

Runs on **Termux** too — the same config branches on `$TERMUX_VERSION` (falls back to `screen-256color`). `Alt+h`/`Alt+l` cycle windows there as well; nwc leaves them (and `Alt+Space`) alone. Install/symlink steps: `termux/README.md` → *Editor & tmux*.

---

## Keybinds

Arch rices (niri, i3, hyprland) use `Mod` (Super) for keybinds.

Guix/ratpoison works differently — every bind goes through a **prefix key** (`C-t`, i.e. Ctrl+t), then a second key. There is no held modifier. Think of it like Tmux.

| Action | Arch (`Mod+`) | Guix (`C-t` then) |
|--------|--------------|-------------------|
| Terminal | `Return` | `c` |
| Launcher | `d` | `d` |
| Browser | `b` | `b` |
| Emacs | — | `e` |
| Close window | `Shift+q` | `q` |
| Exit | `q` | `Q` |
| Focus directional | `h/j/k/l` | `h/j/k/l` |
| Cycle focus | `Tab` | `n` / `p` |
| Move window | `Shift+h/j/k/l` | `H/J/K/L` |
| Switch workspace | `1-9` | `1-9` |
| Move window to workspace | `Shift+1-9` | `!/@/#/$/%/^/&/*/( ` |
| Lock screen | `Escape` | `Escape` |
| Screenshot | `Print` | `Print` |

### Ratpoison notes

- **Workspaces are called groups** in ratpoison. `C-t 1` switches to group 1. Groups must exist before you can switch — ratpoison creates them on first use.
- **Moving windows between groups**: `C-t !` moves the current window to group 1, `C-t @` to group 2, and so on (Shift+number).
- **Lock screen** uses `slock` — a minimal suckless screen locker. Screen goes black, type password to unlock, no UI.
- **Focus** is directional (`hjkl`) when windows are split, or use `C-t n`/`C-t p` to cycle through all windows.

## License

**GPL-3.0-or-later** — GNU General Public License, version 3 or (at your option)
any later version. Full text in [`LICENSE`](LICENSE).

Vendored/third-party files keep their own upstream licenses — notably the
suckless `config.h` files (ISC/MIT), and the IceCat branding assets.

### Installed packages

The GPL-3.0 licence covers only the scripts and configs in this repository.
The software they download, build, or install (kernels, toolchains, desktop
environments, browsers, fonts, firmware, overlays, and so on) is not part of
legenddots. Each package is distributed under its own licence by its upstream
authors, and you must follow those terms. Some of it, such as Brave, Broadcom
`wl`/`broadcom-sta`, Apple/Intel firmware, and Nerd Fonts, is under non-GPL or
non-free terms. Check each project's licence before redistributing it, or use
your distro's tools to list them (for example `ACCEPT_LICENSE` and
`equery`/`portageq` on Gentoo, `meta.license` on Nix, `license` fields in Guix).

