#!/usr/bin/env bash
# Install native Termux dependencies and build nwc, the repo's wlroots compositor.
# Run inside Termux (not proot):  bash ~/legenddots/termux/setup.sh
set -u

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
say()  { echo ":: $*"; }
warn() { echo "!! $*" >&2; }

# ── 1. Repos ──────────────────────────────────────────────────────────────────
# GUI/Wayland packages live in x11-repo, not the default Termux repo.
say "Enabling x11-repo (wlroots/foot live there)..."
pkg install -y x11-repo >/dev/null 2>&1 || true
say "Refreshing package lists..."
pkg update -y >/dev/null 2>&1 || true

# Upgrade everything to matching versions. Termux packages share ABIs (protobuf
# ↔ abseil, etc.); installing new packages against a half-upgraded system causes
# runtime "cannot locate symbol" linker errors. Keeping the set in sync avoids it.
say "Upgrading installed packages to matching versions (avoids ABI mismatches)..."
pkg upgrade -y >/dev/null 2>&1 || true

# ── 2. Toolchain + terminal + launcher (never blocks on Wayland lib names) ────
say "Installing toolchain + terminal + Termux:X11 launcher..."
pkg install -y clang make pkg-config libxkbcommon foot termux-x11-nightly neovim \
  || warn "some of these failed — continuing; wlroots is the critical one below"

# A Wayland launcher for :Nwc launcher. Which one is packaged varies across
# Termux mirrors (fuzzel is often absent), so install the first that resolves.
say "Installing an app launcher (for :Nwc launcher / <leader>wd)..."
GOTLAUNCHER=""
# Prefer Wayland GUI launchers, then X11 ones (rofi/dmenu — they pop up on the
# Termux:X11 server; the picked app still launches into nwc over Wayland).
for l in fuzzel wofi tofi bemenu rofi dmenu; do
  pkg install -y "$l" >/dev/null 2>&1 && { echo "   + $l"; GOTLAUNCHER=1; break; }
done
# Last resort: fzf terminal launcher (foot + fzf are always available in Termux).
if [[ -z "$GOTLAUNCHER" ]]; then
  say "   no GUI launcher packaged here — installing fzf for the terminal fallback"
  pkg install -y fzf >/dev/null 2>&1 && echo "   + fzf (:Nwc launcher → foot + fzf picker)" \
    || warn "   fzf install failed — :Nwc launcher will warn if nothing is set"
fi

# X11 dev/protocol packages: wlroots is built with the X11 backend (needed to
# nest inside Termux:X11), so its pkg-config graph Requires xproto/xcb/x11/etc.
# Termux installs wlroots's *runtime* X libs but not these dev/proto .pc files,
# and a single missing one makes `pkg-config --cflags wlroots-0.20` fail silently
# (no -I paths → "wlr/backend.h not found"). xorgproto (→ xproto.pc) is the key
# one. Install them ONE AT A TIME so a single unavailable name doesn't abort the
# whole batch (apt is all-or-nothing per command).
say "Installing X11 dev/protocol packages (wlroots pkg-config deps)..."
# wayland-protocols provides xdg-shell.xml, which we scan into a header (wlroots'
# own wlr_xdg_shell.h includes the generated "xdg-shell-protocol.h").
for p in xorgproto libxcb libx11 libxau libxdmcp libdrm wayland-protocols; do
  pkg install -y "$p" >/dev/null 2>&1 && echo "   + $p" \
    || warn "   (could not install $p — may be unavailable under that name)"
done

# wayland-scanner ships with the 'wayland' package (pulled in by wlroots).
if ! command -v wayland-scanner >/dev/null 2>&1; then
  pkg install -y wayland >/dev/null 2>&1 || true
fi

# ── 3. wlroots (pulls the correct Wayland lib transitively) ───────────────────
say "Installing wlroots..."
if ! pkg install -y wlroots; then
  warn "Could not install wlroots. Your mirror may be stale."
  warn "Fix: run 'termux-change-repo', pick a different mirror, then re-run this."
  exit 1
fi

# ── 4. Verify the dev files are actually present ──────────────────────────────
WLROOTS_PC=$(pkg-config --list-all 2>/dev/null | awk '/^wlroots/{print $1; exit}')
if [[ -z "$WLROOTS_PC" ]]; then
  warn "wlroots installed but no wlroots*.pc found in pkg-config's path."
  warn "Contents of \$PREFIX/lib/pkgconfig:"
  ls "$PREFIX/lib/pkgconfig" | grep -i wl >&2 || true
  warn "Try: termux-change-repo → fresh mirror → re-run."
  exit 1
fi
if ! pkg-config --exists wayland-server; then
  warn "wayland-server pkg-config missing (should have come in with wlroots)."
  warn "Try: termux-change-repo → fresh mirror → re-run."
  exit 1
fi

WLROOTS_VER=$(pkg-config --modversion "$WLROOTS_PC" 2>/dev/null || echo "?")
say "Found $WLROOTS_PC (version $WLROOTS_VER)"
case "$WLROOTS_VER" in
  0.20*) : ;;  # what nwc targets
  *) warn "nwc targets the wlroots 0.20 API; you have $WLROOTS_VER."
     warn "It may still build, or the compiler may flag a few renamed symbols."
     warn "If it errors, diff the C in lua/nwc.lua against upstream tinywl for $WLROOTS_VER"
     warn "  (gitlab.freedesktop.org/wlroots/wlroots, matching tag). See README." ;;
esac

# ── 4b. Confirm wlroots's full pkg-config graph resolves ─────────────────────
if ! pkg-config --cflags "$WLROOTS_PC" >/dev/null 2>&1; then
  warn "pkg-config can't resolve $WLROOTS_PC's dependency graph. Missing .pc:"
  pkg-config --cflags "$WLROOTS_PC" 2>&1 | grep -i "not found" >&2 || true
  warn "Install the package that provides the named .pc (e.g. xproto → xorgproto,"
  warn "xcb-* → libxcb, xrender → libxrender) and re-run."
  exit 1
fi

# ── 4c. Confirm we can generate the xdg-shell protocol header ────────────────
XML_DIR=$(pkg-config --variable=pkgdatadir wayland-protocols 2>/dev/null)
XML_DIR="${XML_DIR:-$PREFIX/share/wayland-protocols}"
if [[ ! -f "$XML_DIR/stable/xdg-shell/xdg-shell.xml" ]]; then
  warn "xdg-shell.xml not found under $XML_DIR — install 'wayland-protocols':"
  warn "    pkg install wayland-protocols"
  warn "(wlroots' wlr_xdg_shell.h needs the generated xdg-shell-protocol.h.)"
  exit 1
fi

# ── 5. Build ──────────────────────────────────────────────────────────────────
say "Building nwc..."
if nvim --headless -u NONE --cmd "set rtp^=$ROOT" -c 'lua local b, e = require("nwc").build(true); io.stderr:write((b or e) .. "\n"); os.exit(b and 0 or 1)'; then
  cat <<MSG

:: Success — built nwc (cached in ${XDG_CACHE_HOME:-$HOME/.cache}/nwc)

Next:
  1. Install the *Termux:X11* app (the X server) from F-Droid or
     github.com/termux/termux-x11 — the package above is only the launcher.
     For the Termux:GUI backend instead, install the Termux:GUI app.
  2. Launch (Termux:X11):  bash $DIR/start   (then open the Termux:X11 app)
     Or (Termux:GUI):      WLR_BACKENDS=tgui nvim -c 'Nwc start'

Keys, in any window: Alt+j / Alt+k focus next / prev · Alt+f fullscreen ·
  Alt+Shift+c close · Alt+Return terminal · Alt+d launcher · Alt+Esc quit.
  (From Neovim, leader is Space: <leader>wt terminal, <leader>wd launcher,
  <leader>wq quit; those act on Neovim's own window.)
MSG
else
  warn "Build failed. If the errors are about wlr/* symbols, it's a wlroots"
  warn "version mismatch ($WLROOTS_VER vs the 0.20 nwc targets)."
  warn "Paste the first few compiler errors and I'll adapt the source."
  exit 1
fi

# ── 6. Optional: a Wayland browser in a proot (opt-in) ────────────────────────
# Neither is part of the core install; both are proot stacks. Offer a choice,
# default No:
#   [y] genuine GNU IceCat  — via Guix. Heavy: may build from source (hours).
#   [f] Firefox ESR         — via Debian proot. DFSG-free, prebuilt aarch64, fast.
if [[ "${ICECAT:-}" == "1" ]]; then
  BROWSER=y
elif [[ "${FIREFOX:-}" == "1" ]]; then
  BROWSER=f
else
  echo ""
  echo "Set up a browser now? (optional — both run in a proot inside nwc)"
  echo "  [y] genuine GNU IceCat   (Guix — heavy/slow, may build from source)"
  echo "  [f] Firefox ESR          (Debian proot — DFSG-free, prebuilt, fast)"
  echo "  [N] skip"
  read -t 15 -r BROWSER || true; echo
fi
case "${BROWSER,,}" in
  y|yes|icecat)  bash "$DIR/icecat.sh" ;;
  f|firefox)     bash "$DIR/firefox.sh" ;;
  *) echo ":: Skipping. Later:  bash $DIR/icecat.sh  (IceCat)  |  bash $DIR/firefox.sh  (Firefox ESR)" ;;
esac
