#!/usr/bin/env bash
# =============================================================================
# Gentoo Install Script — MacBook Air 6,2 (THE FINAL PERFECTION)
# =============================================================================
set -euo pipefail

# ── Colours & Functions ──────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; CYAN='\033[0;36m'; NC='\033[0m'
header() { echo -e "\n\033[1m\033[36m── $* \033[0m"; }

# ── Configuration (10s prompts, defaults to WD-40 + doas if untouched) ───────
if [[ -z "${ENABLE_WD40:-}" ]]; then
  echo -e "${CYAN}Apply WD-40 (mask optional rust USE flag)? [Y/n] (10s, default: Y)${NC}"
  read -t 10 -r WD40_ANSWER || true; echo
  case "${WD40_ANSWER,,}" in
    n|no) ENABLE_WD40="false" ;;
    *)    ENABLE_WD40="true" ;;
  esac
fi

if [[ -z "${PRIV_ESC:-}" ]]; then
  echo -e "${CYAN}Privilege escalation tool? [doas/sudo] (10s, default: doas)${NC}"
  read -t 10 -r PRIV_ANSWER || true; echo
  case "${PRIV_ANSWER,,}" in
    sudo) PRIV_ESC="sudo" ;;
    *)    PRIV_ESC="doas" ;;
  esac
fi

# ── Pre-flight ───────────────────────────────────────────────────────────────
[[ $EUID -eq 0 ]] || exit 1
swapoff -a || true
umount -l /dev/sda* 2>/dev/null || true
wipefs -af /dev/sda

# ── Disk Setup ────────────────────────────────────────────────────────────────
header "Disk Management"
sgdisk --zap-all /dev/sda
sgdisk --new=1:0:+512M --typecode=1:ef00 /dev/sda
sgdisk --new=2:0:+8G   --typecode=2:8200 /dev/sda
sgdisk --new=3:0:0     --typecode=3:8304 /dev/sda
partprobe /dev/sda && udevadm settle

mkfs.fat -F32 /dev/sda1
mkswap /dev/sda2 && swapon /dev/sda2
mkfs.ext4 -F /dev/sda3

mkdir -p /mnt/gentoo
mount /dev/sda3 /mnt/gentoo
mkdir -p /mnt/gentoo/boot/efi
mount /dev/sda1 /mnt/gentoo/boot/efi

# ── Stage3 Unpack ─────────────────────────────────────────────────────────────
cd /mnt/gentoo
MIRROR="https://mirror.init7.net/gentoo"
STAGE3_PATH=$(curl -s "${MIRROR}/releases/amd64/autobuilds/latest-stage3-amd64-openrc.txt" \
    | grep -v '^#' | grep '\.tar\.xz' | awk '{print $1}' | head -1)
curl -# -O "${MIRROR}/releases/amd64/autobuilds/${STAGE3_PATH}"
tar xpf "$(basename "$STAGE3_PATH")" --xattrs-include='*.*' --numeric-owner
cp -L /etc/resolv.conf /mnt/gentoo/etc/

# Persist the chosen options so resume.sh can re-enter the chroot after a
# crash without re-prompting (the chroot env wrapper below only reaches
# this first run).
{
  echo "ENABLE_WD40=${ENABLE_WD40}"
  echo "PRIV_ESC=${PRIV_ESC}"
} > /mnt/gentoo/etc/gentoo-install.env

# ── CHROOT LOGIC ──────────────────────────────────────────────────────────────
cat << 'CHROOT_EOF' > /mnt/gentoo/tmp/inside.sh
#!/bin/bash
set -euo pipefail
export DEBUGINFOD_URLS=""
export DEBUGINFOD_URLS_CERT_PATH=""
set +u; source /etc/profile; set -u
export PATH="/usr/sbin:/usr/local/sbin:/sbin:${PATH}"
TIMING_LOG=/var/log/gentoo-install-timing.log
mkdir -p "$(dirname "$TIMING_LOG")"
# Each header() call marks a new phase; logging the elapsed time since the
# previous call gives real per-phase durations for free, no per-step
# bookkeeping needed. Skipped (already-done) steps never call header(), so
# a resumed run's deltas only cover phases that actually ran this time.
header() {
  local now ts
  now=$(date +%s)
  ts=$(date '+%T')
  if [[ -n "${_PHASE_NAME:-}" ]]; then
    printf '[%s] %s -- finished after %dm%02ds\n' "$ts" "$_PHASE_NAME" \
      $(( (now - _PHASE_START) / 60 )) $(( (now - _PHASE_START) % 60 )) >> "$TIMING_LOG"
  fi
  _PHASE_NAME="$*"
  _PHASE_START="$now"
  printf '[%s] %s -- starting\n' "$ts" "$*" >> "$TIMING_LOG"
  echo -e "\n\033[1m\033[36m── $* \033[0m"
}

# resume.sh re-enters this same script after a crash; pick up the options
# chosen on the original run if they weren't passed in via the environment.
if [[ ( -z "${ENABLE_WD40:-}" || -z "${PRIV_ESC:-}" ) && -f /etc/gentoo-install.env ]]; then
  source /etc/gentoo-install.env
fi
ENABLE_WD40="${ENABLE_WD40:-true}"
PRIV_ESC="${PRIV_ESC:-doas}"

# ── Step checkpointing — lets resume.sh skip steps already completed ────────
STATE_FILE=/etc/gentoo-install.state
touch "$STATE_FILE"
step_done() { grep -qx "$1" "$STATE_FILE"; }
mark_step() { echo "$1" >> "$STATE_FILE"; }

# Allow overcommit so portage fork() calls don't fail with ENOMEM
# when the live-CD RAM is under pressure during heavy package builds
echo 1 > /proc/sys/vm/overcommit_memory
echo 262144 > /proc/sys/vm/max_map_count

# 1. PORTAGE SYNC & HARDENED PROFILE
if ! step_done portage_sync; then
  header "Syncing portage tree..."
  emerge-webrsync
  eselect profile set default/linux/amd64/23.0/no-multilib/hardened
  mark_step portage_sync
fi

# 2. KEYWORDS
# ACCEPT_KEYWORDS="~amd64" in make.conf already accepts all testing packages.
# Only need package.accept_keywords for the overlay wildcards so portage
# knows to trust packages from those repos.
mkdir -p /etc/portage/package.accept_keywords
{
  echo "*/*::guru ~amd64"
  echo "*/*::hyproverlay ~amd64"
  echo "*/*::another-brave-overlay ~amd64"
} > /etc/portage/package.accept_keywords/legend

# 3. MAKE.CONF
cat > /etc/portage/make.conf << 'EOF'
COMMON_FLAGS="-march=haswell -O2 -pipe"
CFLAGS="${COMMON_FLAGS}"
CXXFLAGS="${COMMON_FLAGS}"
MAKEOPTS="-j3"
# usepkg=y: reuse an already-built local binary package instead of
# recompiling if one matches (huge win on a resumed/repeated run).
# getbinpkg stays off -- Gentoo's official remote binhost only covers
# stock amd64/17.1 desktop profiles; for hardened it only ships the
# packages already in stage3, so it wouldn't help with anything we
# actually spend time compiling here (kernel, LLVM, clang, mesa, ...).
# autounmask-write/continue: when a dependency needs a USE flag this script
# didn't set explicitly (transitive deps shift between portage tree syncs),
# write the needed package.use change and keep going in the same invocation
# instead of halting and waiting on a manual `emerge --autounmask-write`
# rerun -- this script runs unattended, nothing's there to do that.
EMERGE_DEFAULT_OPTS="--jobs=1 --load-average=3 --quiet-build=y --usepkg=y --getbinpkg=n --backtrack=100 --autounmask-write=y --autounmask-continue=y"
CPU_FLAGS_X86="aes avx avx2 bmi bmi2 f16c fma3 mmx mmxext pclmul popcnt sse sse2 sse3 sse4_1 sse4_2 ssse3"
VIDEO_CARDS="intel"
ABI_X86="64"
LLVM_TARGETS="X86"
# -cuda/-rocm/-vdpau: Intel-only hardware, no Nvidia/AMD GPU stack needed
# -nls: skip building/installing translation catalogs (English-only system),
# shaves a little off nearly every package that has the flag
# -introspection: skips generating GObject introspection (.gir/.typelib) data
# for the glib/gtk-adjacent stack -- only needed by GIR consumers like
# gnome-shell extensions or python-gi scripting, neither of which this niri
# setup uses
# -gtk-doc/-doc: skip building each package's own HTML/API documentation
# -static-libs: skip building the .a alongside the .so most packages offer
# -- this is a CLI/desktop system, nothing here links anything statically
USE="udev elogind dbus wayland alsa -systemd -gnome -kde -qt5 -cups -pulseaudio -cuda -rocm -vdpau -nls -introspection -gtk-doc -doc -static-libs"
# Single python target instead of three -- packages using python-r1/
# distutils-r1 (a lot of them) build their python bindings once per
# PYTHON_TARGETS entry, so three targets means triple the python-related
# build work for versions this system never actually uses.
PYTHON_TARGETS="python3_13"
PYTHON_SINGLE_TARGET="python3_13"
# parallel-fetch: download the next package's sources while the current
# one compiles, instead of fetch-then-build-then-fetch serially.
# buildpkg: cache every built package as a binary in PKGDIR so a
# resumed/repeated emerge of the same package (e.g. after a crash, or the
# forced kernel/base_system re-runs resume.sh does for the broadcom-sta
# fix) can reuse it via usepkg instead of recompiling from source.
FEATURES="ccache parallel-fetch buildpkg"
CCACHE_DIR="/var/cache/ccache"
PKGDIR="/var/cache/binpkgs"
ACCEPT_KEYWORDS="~amd64"
ACCEPT_LICENSE="*"
# Nearest mirrors to Sweden -- Lysator (Linköping, SE) first, dotsrc.org
# (Denmark) as fallback. Portage tries them left-to-right per file.
GENTOO_MIRRORS="https://ftp.lysator.liu.se/gentoo https://mirrors.dotsrc.org/gentoo"
EOF

mkdir -p /var/cache/ccache /var/cache/binpkgs
chown -R portage:portage /var/cache/ccache /var/cache/binpkgs

# FEATURES="ccache" above is a no-op until the ccache package itself is
# installed -- without it portage warns "no masquerade dir can be found
# in /usr/lib*/ccache/bin" and silently skips caching for every build.
# Must happen before the kernel/LLVM/clang builds to actually save anything.
if ! step_done ccache; then
  emerge dev-util/ccache
  # ccache defaults to a 5GiB max-size, which a single LLVM+clang+mesa+kernel
  # build cycle can blow through on its own -- once full, ccache starts
  # evicting old entries (LRU), so a resumed/repeated install gets far fewer
  # cache hits than it should. Compression keeps the larger cache from eating
  # disproportionate disk on a laptop SSD.
  CCACHE_DIR=/var/cache/ccache ccache --max-size=12G
  CCACHE_DIR=/var/cache/ccache ccache --set-config=compression=true
  chown -R portage:portage /var/cache/ccache
  mark_step ccache
fi

# mold -- a standalone C++ linker (no LLVM dependency, builds fine with gcc,
# so no chicken-and-egg problem using it to link LLVM/clang/mesa themselves).
# Dramatically faster and lighter on RAM than the default ld.bfd for linking
# huge binaries like clang and libLLVM.so -- linking is a serial, memory-
# heavy step MAKEOPTS/--jobs can't parallelize away, so this cuts real time
# without touching the parallelism/OOM tradeoff already settled at -j3.
if ! step_done mold; then
  # All of mold's own USE flags (debug, mimalloc, test) are already
  # default-off upstream and untouched by this profile -- pinned explicitly
  # anyway so it stays minimal even if a future profile update changes that.
  mkdir -p /etc/portage/package.use
  echo "sys-devel/mold -debug -mimalloc -test" > /etc/portage/package.use/mold
  emerge sys-devel/mold
  mark_step mold
fi

# O1 env override for slow packages — halves compile time with no practical
# runtime impact since these are build tools / shader compilers, not hot paths.
# LDFLAGS routes their link step through mold instead of the default ld.bfd.
mkdir -p /etc/portage/env /etc/portage/package.env
echo 'CFLAGS="-march=haswell -O1 -pipe"
CXXFLAGS="-march=haswell -O1 -pipe"
LDFLAGS="-fuse-ld=mold"' > /etc/portage/env/O1.conf

{
  echo "llvm-core/llvm O1.conf"
  echo "llvm-core/clang O1.conf"
  echo "media-libs/mesa O1.conf"
} > /etc/portage/package.env/O1

# package.use — set before any emerge so deps pick up the right flags
mkdir -p /etc/portage/package.use

# llvm-core/llvm and llvm-core/clang both default to USE="debug" upstream,
# which builds in assertions and extra debug codepaths -- this isn't a
# debug *build type*, it's always-on overhead in every compile this LLVM/
# clang ever does afterwards (e.g. mesa's shader compiler at runtime), on
# top of slowing down building LLVM/clang itself. clang also defaults to
# USE="extra" (clangd, clang-tidy, ...) and "static-analyzer" (scan-build),
# neither of which this system uses since gcc is the system compiler.
# -libffi drops llvm's (default-on) libffi interpreter-call binding --
# marginal build-time saving, but it's dead weight nothing here exercises.
{
  echo "llvm-core/llvm -debug -binutils-plugin -libffi"
  echo "llvm-core/clang -debug -extra -static-analyzer"
} > /etc/portage/package.use/llvm

# llvm-runtimes/clang-runtime defaults USE="+sanitize" on, which pulls in
# llvm-runtimes/compiler-rt-sanitizers -- a separate package that builds 15
# distinct instrumented runtime libraries (asan, tsan, msan, ubsan, lsan,
# dfsan, hwasan, libfuzzer, memprof, cfi, scudo, safestack, xray,
# ctx-profile, gwp-asan), one full compile pass each. Those are for
# instrumenting C/C++ programs being developed with -fsanitize=... flags,
# not something this system ever does. Nothing else depends on "sanitize"
# being on (REQUIRED_USE only goes the other way: sanitize needs
# compiler-rt, not vice versa), so this is a clean skip.
# The hardened profile also defaults USE="openmp" on globally, which here
# pulls in llvm-runtimes/openmp (clang's own OpenMP runtime, libomp) --
# unused, since gcc is the system compiler and has its own independent
# OpenMP support; nothing here ever invokes clang with -fopenmp.
echo "llvm-runtimes/clang-runtime -sanitize -openmp" > /etc/portage/package.use/llvm-runtimes

# PipeWire must expose a sound-server so wireplumber can act as its session manager
echo "media-video/pipewire sound-server" > /etc/portage/package.use/pipewire

# wireplumber needs elogind for seat/session management (we have no systemd)
echo "media-video/wireplumber elogind" > /etc/portage/package.use/wireplumber

# polkit must use elogind for privilege checks on a running seat
echo "sys-auth/polkit elogind" > /etc/portage/package.use/polkit

# NetworkManager: enable nmtui/nmcli tools
echo "net-misc/networkmanager tools" > /etc/portage/package.use/networkmanager


# elogind itself needs pam so login sessions are tracked properly
echo "sys-auth/elogind pam" > /etc/portage/package.use/elogind

# Waybar needs tray support and gtk-layer-shell for Wayland
echo "gui-apps/waybar tray" > /etc/portage/package.use/waybar

# Only build JetBrains Mono; building all ~3.5GB of nerd fonts is impractical
echo "media-fonts/nerdfonts jetbrainsmono" > /etc/portage/package.use/nerdfonts


# libglvnd X flag is off by default; mesa requires libglvnd[X] for GLX/XWayland
echo "media-libs/libglvnd X" > /etc/portage/package.use/libglvnd

# mesa defaults USE="llvm" on (gallium llvmpipe software rasterizer, AMD
# radeonsi, rusticl). VIDEO_CARDS is "intel" only (Haswell uses crocus) -- the native Intel
# driver doesn't touch the LLVM gallium backend, so this is pure waste here,
# and it's one of the bigger individual mesa build-time costs.
echo "media-libs/mesa -llvm" > /etc/portage/package.use/mesa

# Terminal-only emacs (no X/GTK GUI) — runs in alacritty like neovim; used via
# the emacs --daemon + emacsclient. tree-sitter for fast in-terminal syntax.
echo "app-editors/emacs -X -gtk tree-sitter" > /etc/portage/package.use/emacs


# Desktop X11 libs needed by GTK/pango chain on Wayland
echo "x11-libs/cairo X" > /etc/portage/package.use/xlibs
echo "x11-libs/pango X" >> /etc/portage/package.use/xlibs
echo "x11-libs/libxkbcommon X" >> /etc/portage/package.use/xlibs
echo "dev-libs/libdbusmenu gtk3" >> /etc/portage/package.use/xlibs
# cairomm/atkmm wrap cairo and need the same X flag
echo "dev-cpp/cairomm X" >> /etc/portage/package.use/xlibs
echo "dev-cpp/atkmm X" >> /etc/portage/package.use/xlibs
# gtk+ and gtkmm too: brave-browser-nightly and qemu[gtk] hard-require gtk+:3[X],
# and gtkmm[X=] must match. Miss these and `--changed-use @world` slot-conflicts.
echo "x11-libs/gtk+:3 X" >> /etc/portage/package.use/xlibs
echo "dev-cpp/gtkmm X" >> /etc/portage/package.use/xlibs
echo "dev-python/pyqt6 webchannel" >> /etc/portage/package.use/xlibs

# 4. OVERLAYS
if ! step_done overlays; then
  header "Setting up overlays..."
  emerge --oneshot app-eselect/eselect-repository dev-vcs/git
  eselect repository enable guru
  eselect repository add another-brave-overlay git \
      https://github.com/falbrechtskirchinger/another-brave-overlay.git || true
  eselect repository add hyproverlay git \
      https://codeberg.org/hyproverlay/hyproverlay.git || true
  emaint sync --repo guru                  || true
  emaint sync --repo another-brave-overlay || true
  emaint sync --repo hyproverlay           || true
  mark_step overlays
fi

# 5. WD-40 (de-rust the profile): masks the "rust" USE flag wherever a
#    package can be built without it. Can't eliminate rust entirely --
#    x11-terms/alacritty AND gui-wm/niri below are themselves written in
#    Rust and need dev-lang/rust regardless of this. Skip with
#    ENABLE_WD40=false.
if ! step_done wd40; then
  if [[ "$ENABLE_WD40" == "true" ]]; then
    header "Applying WD-40..."
    eselect repository create local || true
    echo "profile-formats = portage-2" >> /var/db/repos/local/metadata/layout.conf
    mkdir -p /var/db/repos/local/profiles/wd40-hardened
    echo "8" > /var/db/repos/local/profiles/wd40-hardened/eapi
    {
      echo "gentoo:default/linux/amd64/23.0/no-multilib/hardened"
      echo "gentoo:features/wd40"
    } > /var/db/repos/local/profiles/wd40-hardened/parent
    echo "amd64 wd40-hardened stable" > /var/db/repos/local/profiles/profiles.desc
    WD40_NUM=$(eselect profile list | sed -n 's/^[[:space:]]*\[\([0-9]\+\)\][[:space:]]\+local:wd40-hardened.*/\1/p')
    eselect profile set "${WD40_NUM}"

    # features/wd40/package.mask blanket-masks packages that hard-require rust
    # (no optional USE flag to strip) instead of leaving them buildable --
    # alacritty is one of them, but it's in the base package list regardless,
    # so unmask it specifically rather than disabling WD-40 wholesale.
    # gnome-base/librsvg is the same situation, one step removed: pavucontrol
    # pulls in GTK4 (gtkmm), and GTK4 hard-requires librsvg for SVG icon
    # rendering -- every librsvg version newer than 2.40 has been Rust-only
    # for years, and 2.40 itself was never keyworded for amd64, so there's no
    # rust-free version to fall back to here either.
    mkdir -p /etc/portage/package.unmask
    {
      echo "x11-terms/alacritty"
      echo "gnome-base/librsvg"
    } > /etc/portage/package.unmask/wd40-exceptions
    rm -f /etc/portage/package.unmask/alacritty

    # librsvg also defaults IUSE="+introspection +vala" on, and its own
    # REQUIRED_USE is "vala? ( introspection )" -- since the global USE trim
    # above already turns introspection off (unused without GNOME Shell/
    # python-gi), leaving vala on by itself violates that constraint. Nothing
    # here needs librsvg's Vala bindings either, so turn both off explicitly
    # to satisfy REQUIRED_USE instead of relying on the global flag alone.
    echo "gnome-base/librsvg -introspection -vala" > /etc/portage/package.use/librsvg
  else
    header "Skipping WD-40 (ENABLE_WD40=false)..."
  fi
  mark_step wd40
fi

# 6. KERNEL (gentoo-sources + manual hardening; hardened-sources was removed
#    from the Gentoo tree in 2024/2025)
if ! step_done kernel; then
  header "Building kernel..."

  # ACCEPT_KEYWORDS="~amd64" in make.conf is needed for the overlay packages,
  # but it also lets the kernel itself float on the bleeding-edge testing
  # series -- which net-wireless/broadcom-sta's unmaintained out-of-tree
  # source reliably fails to compile against (compat patches for it lag
  # behind by design). ACCEPT_KEYWORDS is an *incremental* portage variable
  # (like USE): just setting it to "amd64" here would only add to the
  # inherited "~amd64" from make.conf, not replace it -- "~amd64" already
  # implies "accept testing too", so that would be a no-op. The leading
  # "-~amd64" explicitly drops the inherited testing acceptance first, so
  # this one emerge call is genuinely restricted to the latest *stable*
  # release without touching the testing-wide default everything else uses.
  # Pin to the 6.18 longterm — an unpinned emerge now floats to the 7.x series,
  # which net-wireless/broadcom-sta's out-of-tree wl.ko does not build against.
  emerge "=sys-kernel/gentoo-sources-6.18*"
  emerge sys-kernel/genkernel sys-kernel/linux-firmware sys-firmware/intel-microcode \
         sys-firmware/wireless-regdb   # regulatory.db — real WiFi regdomain (5 GHz)
  eselect kernel set 1
  cd /usr/src/linux
  make defconfig

  # --- INTEL ME REMOVAL ---
  ./scripts/config -d CONFIG_INTEL_MEI
  ./scripts/config -d CONFIG_INTEL_MEI_ME
  ./scripts/config -d CONFIG_INTEL_MEI_TXE
  ./scripts/config -d CONFIG_INTEL_MEI_HDCP
  ./scripts/config -d CONFIG_INTEL_MEI_PXP

  # --- MBA 6,2 HARDWARE ---
  ./scripts/config -e CONFIG_DRM_I915
  # simpledrm reads EFI GOP framebuffer params (incl. Apple's non-standard
  # stride) and is the only display driver that works with nomodeset on EFI-
  # only machines.  The three options below it wire up the console pipeline:
  # fbdev emulation exposes /dev/fb0 from the DRM device, SYSFB_SIMPLEFB
  # registers the EFI framebuffer as a platform device for simpledrm to claim,
  # and FRAMEBUFFER_CONSOLE puts the kernel text console on that framebuffer.
  # Without all four built-in (=y), nomodeset boots silently with no display.
  ./scripts/config -e CONFIG_DRM_SIMPLEDRM
  ./scripts/config -e CONFIG_DRM_FBDEV_EMULATION
  ./scripts/config -e CONFIG_SYSFB_SIMPLEFB
  ./scripts/config -e CONFIG_FRAMEBUFFER_CONSOLE
  ./scripts/config -e CONFIG_SND_HDA_CODEC_CIRRUS
  ./scripts/config -e CONFIG_HID_APPLE
  ./scripts/config -m CONFIG_MOUSE_BCM5974
  ./scripts/config -e CONFIG_BT -e CONFIG_BT_BREDR -e CONFIG_BT_HCIBTUSB -e CONFIG_BT_HCIBTUSB_BCM -e CONFIG_RFKILL
  ./scripts/config -e CONFIG_SATA_AHCI
  ./scripts/config -e CONFIG_X86_INTEL_PSTATE
  ./scripts/config -e CONFIG_THUNDERBOLT
  ./scripts/config -e CONFIG_USB_XHCI_HCD
  ./scripts/config -e CONFIG_USB_EHCI_HCD
  # ext4 and SCSI disk must be built-in (=y) so the initramfs can mount
  # root without needing any modules -- genkernel copies 0 modules when
  # these are built-in, which is correct, but if they were =m and missing
  # from the initramfs the root mount would silently fail.
  ./scripts/config -e CONFIG_EXT4_FS
  ./scripts/config -e CONFIG_BLK_DEV_SD

  # --- IN-KERNEL CONFIG (/proc/config.gz) ---
  # Exposes the running kernel's exact config at /proc/config.gz. Without it, a
  # future REBUILD_KERNEL can't re-seed from the KNOWN-GOOD running config and
  # falls back to bare `make defconfig` -- which drops the Apple display stack +
  # built-in root drivers and produces a boot-blind kernel. Always keep this on.
  ./scripts/config -e CONFIG_IKCONFIG
  ./scripts/config -e CONFIG_IKCONFIG_PROC

  # --- CUSTOM KERNEL IDENTITY ---
  # gentoo-sources already appends "-gentoo"; add "-legend" so uname -r is
  # "<ver>-gentoo-legend" and the vmlinuz/modules are named to match (that's what
  # rEFInd/GRUB display). AUTO off so no git hash gets appended.
  ./scripts/config --set-str CONFIG_LOCALVERSION "-legend"
  ./scripts/config -d CONFIG_LOCALVERSION_AUTO

  # --- REMOVABLE MEDIA: exFAT + FUSE ---
  # exFAT is the norm on large USB sticks and SD cards (and Ventoy's data
  # partition); FUSE backs userspace filesystems (ntfs-3g, sshfs, mtpfs, etc.).
  # Built as modules so they load on demand.
  ./scripts/config -m CONFIG_EXFAT_FS
  ./scripts/config -m CONFIG_FUSE_FS

  # --- VIRTUALISATION: KVM + networking for QEMU/libvirt ---
  # Haswell is Intel, so kvm_intel. vhost-net accelerates guest networking;
  # tun + bridge provide the tap/bridge devices libvirt/QEMU wire guests to.
  # VIRTUALIZATION is the parent menu — without it olddefconfig drops KVM.
  ./scripts/config -e CONFIG_VIRTUALIZATION
  ./scripts/config -e CONFIG_KVM
  ./scripts/config -e CONFIG_KVM_INTEL
  ./scripts/config -e CONFIG_VHOST_NET
  ./scripts/config -e CONFIG_TUN
  ./scripts/config -e CONFIG_BRIDGE

  # --- NETFILTER / iptables (Waydroid container networking) ---
  # waydroid-net.sh sets up a bridge + iptables NAT/filter/mangle for the Android
  # container. defconfig omits the legacy ip_tables stack, so without these
  # 'iptables' fails with 'Table does not exist', the container gets no network,
  # and Android never boots. Also veth for the container's virtual interface.
  ./scripts/config -e CONFIG_NETFILTER -e CONFIG_NETFILTER_ADVANCED -e CONFIG_NETFILTER_XTABLES -e CONFIG_NETFILTER_XTABLES_LEGACY
  ./scripts/config -e CONFIG_NF_CONNTRACK -e CONFIG_NF_NAT -e CONFIG_NF_TABLES
  ./scripts/config -e CONFIG_IP_NF_IPTABLES -e CONFIG_IP_NF_FILTER -e CONFIG_IP_NF_NAT \
                   -e CONFIG_IP_NF_MANGLE -e CONFIG_IP_NF_TARGET_MASQUERADE
  ./scripts/config -e CONFIG_NETFILTER_XT_TARGET_MASQUERADE \
                   -e CONFIG_NETFILTER_XT_TARGET_CHECKSUM \
                   -e CONFIG_NETFILTER_XT_MATCH_CONNTRACK \
                   -e CONFIG_NETFILTER_XT_MATCH_COMMENT
  ./scripts/config -e CONFIG_VETH

  # --- WAYDROID: Android container (binder) ---
  # Waydroid runs a full Android userspace in an LXC container over the kernel's
  # Android binder IPC. binderfs exposes the binder devices; on kernels ≥5.18
  # ashmem is gone from mainline (Waydroid uses memfd instead), so we don't set
  # CONFIG_ASHMEM — it would just be dropped by olddefconfig on 6.x. And on 6.x
  # there is no CONFIG_ANDROID menu symbol anymore (BINDER_IPC/BINDERFS are the
  # real options, both bool, dep only MMU), so we don't set it either.
  ./scripts/config -e CONFIG_ANDROID_BINDER_IPC
  ./scripts/config -e CONFIG_ANDROID_BINDERFS
  ./scripts/config --set-str CONFIG_ANDROID_BINDER_DEVICES "binder,hwbinder,vndbinder"

  # --- WIRELESS: cfg80211 as a MODULE so the kernel can load regulatory.db from
  # /lib/firmware — needed for a real regdomain (5 GHz WiFi; world/00 blocks it). ---
  ./scripts/config -m CONFIG_CFG80211
  ./scripts/config -e CONFIG_CFG80211_WEXT

  # --- BROADCOM-STA (wl) COMPATIBILITY ---
  # broadcom-sta refuses to build against CONFIG_PREEMPT_RCU (pulled in by
  # PREEMPT_DYNAMIC's default of "Preemptible Kernel") and against the
  # in-tree mac80211 stack it conflicts with -- not just the modprobe.d
  # blacklist (runtime) but the kernel build itself must drop these.
  ./scripts/config -d CONFIG_PREEMPT_DYNAMIC
  ./scripts/config -d CONFIG_PREEMPT
  ./scripts/config -e CONFIG_PREEMPT_NONE
  ./scripts/config -d CONFIG_BRCMSMAC
  ./scripts/config -d CONFIG_BRCMFMAC
  ./scripts/config -d CONFIG_BRCMUTIL
  ./scripts/config -d CONFIG_B43
  ./scripts/config -d CONFIG_B43LEGACY
  ./scripts/config -d CONFIG_SSB
  ./scripts/config -d CONFIG_MAC80211

  # --- HARDENED SECURITY ---
  ./scripts/config -e CONFIG_RANDOMIZE_BASE
  ./scripts/config -e CONFIG_RANDOMIZE_MEMORY
  ./scripts/config -e CONFIG_PAGE_TABLE_ISOLATION
  ./scripts/config -e CONFIG_MITIGATION_RETPOLINE
  ./scripts/config -e CONFIG_RETPOLINE
  ./scripts/config -e CONFIG_STRICT_KERNEL_RWX
  ./scripts/config -e CONFIG_STRICT_MODULE_RWX
  ./scripts/config -e CONFIG_SECURITY_LOCKDOWN_LSM
  ./scripts/config -e CONFIG_SECURITY_LOCKDOWN_LSM_EARLY
  ./scripts/config -d CONFIG_MODULE_SIG_FORCE

  # --- ZSWAP ---
  # Compressed RAM cache in front of the swap partition. Doesn't add RAM or
  # change how many parallel emerge jobs are safe -- it only makes it cheaper
  # when the box *does* swap under the LLVM/mesa/kernel build's memory
  # pressure, by compressing pages in RAM instead of writing them straight to
  # the (much slower) disk swap partition. lz4 over the zstd default: lower
  # CPU cost per page on this 4-thread box, where CPU is already the scarce
  # resource during builds -- zstd's better ratio isn't worth taking cycles
  # away from compiling.
  ./scripts/config -e CONFIG_ZSWAP
  ./scripts/config -e CONFIG_ZSMALLOC
  ./scripts/config -e CONFIG_CRYPTO_LZ4
  ./scripts/config -d CONFIG_ZSWAP_COMPRESSOR_DEFAULT_DEFLATE
  ./scripts/config -e CONFIG_ZSWAP_COMPRESSOR_DEFAULT_LZ4
  ./scripts/config -e CONFIG_ZSWAP_DEFAULT_ON

  make olddefconfig
  make -j3 && make modules_install && make install
  genkernel --no-clean --no-mrproper --kernel-config=/usr/src/linux/.config initramfs
  mark_step kernel
fi

# 7. BASE SYSTEM
if ! step_done base_system; then
  header "Emerging base system..."
  echo "mba" > /etc/hostname
  cat > /etc/hosts << 'EOF'
127.0.0.1   localhost
::1         localhost
127.0.1.1   mba.localdomain mba
EOF

  groupadd -f plugdev
  groupadd -f bluetooth

  PRIV_PKG="app-admin/doas"
  [[ "$PRIV_ESC" == "sudo" ]] && PRIV_PKG="app-admin/sudo"

  emerge \
    sys-apps/pciutils \
    sys-apps/usbutils \
    sys-process/procps \
    app-misc/figlet \
    x11-apps/igt-gpu-tools \
    sys-auth/elogind \
    net-misc/networkmanager \
    net-wireless/wpa_supplicant \
    sys-auth/seatd \
    net-wireless/broadcom-sta \
    net-wireless/bluez \
    "$PRIV_PKG" \
    sys-apps/dbus \
    sys-auth/polkit \
    sys-power/acpid \
    sys-power/tlp \
    sys-apps/lm-sensors \
    net-misc/wget \
    app-shells/zsh \
    dev-vcs/git \
    app-editors/neovim \
    app-editors/emacs \
    media-video/pipewire \
    media-video/wireplumber \
    x11-terms/alacritty \
    llvm-core/llvm \
    llvm-core/clang \
    sys-boot/refind
  mark_step base_system
fi

# 8. DESKTOP (niri + full Wayland stack)
if ! step_done desktop; then
  # guru's media-fonts/nerdfonts-3.4.0 ebuild was refactored upstream
  # (2026-06-26, "DRY up ebuild by generating SRC_URI and IUSE") and the
  # refactor accidentally dropped S="${WORKDIR}". nerd-fonts release
  # tarballs extract flat (no wrapping directory matching ${P}), so
  # without that override the default S="${WORKDIR}/${P}" never exists
  # on disk and the build dies in the prepare phase before src_prepare
  # even runs. guru has thin-manifests=true (only DIST/tarball checksums
  # are tracked, not the ebuild text itself), so patching the synced copy
  # in place needs no Manifest regen.
  NERDFONTS_EBUILD="/var/db/repos/guru/media-fonts/nerdfonts/nerdfonts-3.4.0.ebuild"
  if [[ -f "$NERDFONTS_EBUILD" ]] && ! grep -q '^S="${WORKDIR}"' "$NERDFONTS_EBUILD"; then
    sed -i '/^FONT_SUFFIX=""$/a\
S="${WORKDIR}"' "$NERDFONTS_EBUILD"
  fi

  # dev-cpp/glibmm-2.88.1 (pulled in by dev-cpp/gtkmm, for pavucontrol's
  # GTK4 dependency) hardcodes -Dmaintainer-mode=true unconditionally (a
  # temporary upstream workaround, see the ebuild's own XXX comment) --
  # that runs gmmproc's binding codegen on every build, not just when the
  # gtk-doc USE flag is on, and gmmproc's DocsParser.pm unconditionally
  # `use`s Perl's XML::Parser module. The ebuild's BDEPEND only pulls
  # dev-lang/perl itself behind gtk-doc, missing this module entirely, so
  # the compile dies with "Can't locate XML/Parser.pm in @INC" regardless
  # of USE flags. Pre-emerge it so it's already present when glibmm builds.
  emerge --oneshot dev-perl/XML-Parser

  header "Emerging desktop..."
  emerge \
    gui-wm/niri \
    gui-apps/waybar \
    gui-apps/fuzzel \
    gui-apps/swaylock \
    gui-apps/swaybg \
    gui-apps/grim \
    gui-apps/slurp \
    gui-apps/wl-clipboard \
    x11-misc/dunst \
    gui-libs/xdg-desktop-portal-wlr \
    gnome-extra/polkit-gnome \
    media-sound/pavucontrol \
    x11-misc/xdg-utils \
    x11-misc/xdg-user-dirs \
    media-fonts/nerdfonts \
    www-client/brave-browser-nightly
  mark_step desktop
fi

# 9. LOCALIZATION & USER
if ! step_done localization_user; then
  header "Localizing and creating user..."
  echo "Europe/Stockholm" > /etc/timezone
  emerge --config sys-libs/timezone-data
  sed -i 's/keymap="us"/keymap="se"/' /etc/conf.d/keymaps
  echo "en_US.UTF-8 UTF-8" >> /etc/locale.gen
  echo "sv_SE.UTF-8 UTF-8" >> /etc/locale.gen
  locale-gen
  eselect locale set en_US.utf8
  env-update && set +u && source /etc/profile && set -u

  groupadd -f seat
  groupadd -f render
  useradd -m -G wheel,audio,video,render,input,usb,plugdev,bluetooth,seat -s /bin/zsh legend || true
  echo "legend:$(openssl passwd -6 'legendary')" | chpasswd -e
  echo "root:$(openssl passwd -6 'legendary123')" | chpasswd -e

  if [[ "$PRIV_ESC" == "sudo" ]]; then
    echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/wheel
    chmod 0440 /etc/sudoers.d/wheel
  else
    SEATD_BIN=$(command -v seatd 2>/dev/null || echo /usr/bin/seatd)
    printf 'permit nopass legend as root cmd %s\npermit persist legend as root\n' "$SEATD_BIN" > /etc/doas.conf
    chmod 0400 /etc/doas.conf
  fi

  # Dotfiles
  su - legend -c "git clone https://github.com/legendarymsr/legenddots ~/legenddots"
  su - legend -c "mkdir -p ~/Pictures/Screenshots"
  su - legend -c "
      mkdir -p ~/.config/alacritty ~/.config/niri
      ln -sfn ~/legenddots/alacritty.toml       ~/.config/alacritty/alacritty.toml
      ln -sfn ~/legenddots/.zshrc               ~/.zshrc
      ln -sfn ~/legenddots/niri/config.kdl      ~/.config/niri/config.kdl
      ln -sfn ~/legenddots/niri/waybar          ~/.config/waybar
      ln -sfn ~/legenddots/niri/fuzzel          ~/.config/fuzzel
      ln -sfn ~/legenddots/niri/dunst           ~/.config/dunst
      ln -sfn ~/legenddots/niri/swaylock        ~/.config/swaylock
      ln -sfn ~/legenddots/wallpapers           ~/.config/wallpapers
      mkdir -p ~/.config/swaybg
      ln -sfn ~/legenddots/wallpapers/6orjlq.jpg ~/.config/swaybg/wallpaper.jpg
  "

  xdg-user-dirs-update || true
  mark_step localization_user
fi

# 10. FINALIZE
if ! step_done finalize; then
  header "Finalizing..."

  # fstab
  ROOT_UUID=$(blkid -s UUID -o value /dev/sda3)
  EFI_UUID=$(blkid  -s UUID -o value /dev/sda1)
  SWAP_UUID=$(blkid -s UUID -o value /dev/sda2)
  {
      echo "UUID=${ROOT_UUID}  /          ext4  defaults,noatime  0 1"
      echo "UUID=${EFI_UUID}   /boot/efi  vfat  defaults,noatime  0 2"
      echo "UUID=${SWAP_UUID}  none       swap  sw                0 0"
  } > /etc/fstab

  # Rebuild broadcom-sta against the current kernel.  wl.ko is compiled
  # against the kernel's Module.symvers; if the kernel was rebuilt (config
  # change, etc.) the old wl.ko is stale and modprobe fails silently.
  emerge --quiet net-wireless/broadcom-sta

  # Broadcom wl
  cat > /etc/modprobe.d/broadcom-sta.conf << 'EOF'
blacklist brcmfmac
blacklist brcmsmac
blacklist b43
blacklist b43legacy
blacklist ssb
blacklist bcma
EOF
  grep -q 'modules="wl"' /etc/conf.d/modules 2>/dev/null || \
    echo 'modules="wl"' >> /etc/conf.d/modules

  # Apple keyboard fn-mode
  echo "options hid_apple fnmode=2" > /etc/modprobe.d/hid_apple.conf

  # usbmouse can race bcm5974 and claim the trackpad interface first — blacklist it.
  # Standard USB mice are handled by usbhid, not usbmouse.
  echo "blacklist usbmouse" > /etc/modprobe.d/blacklist-usbmouse.conf
  grep -q bcm5974 /etc/conf.d/modules 2>/dev/null || \
    echo 'modules="${modules} bcm5974"' >> /etc/conf.d/modules

  # Backlight permissions
  mkdir -p /etc/udev/rules.d
  cat > /etc/udev/rules.d/90-backlight.rules << 'EOF'
ACTION=="add", SUBSYSTEM=="backlight", RUN+="/bin/chgrp video /sys/class/backlight/%k/brightness"
ACTION=="add", SUBSYSTEM=="backlight", RUN+="/bin/chmod g+w /sys/class/backlight/%k/brightness"
EOF

  depmod -a "$(ls /lib/modules/ | grep gentoo | sort -V | tail -1)"

  # rEFInd works natively with Apple EFI.  --usedefault writes to the EFI
  # fallback path (/EFI/BOOT/BOOTX64.EFI) so Apple firmware always finds it.
  # sys-boot/refind may already be installed from a prior run; emerge is a
  # no-op if so.
  emerge --quiet sys-boot/refind
  refind-install --usedefault /dev/sda1

  # Rebuild initramfs with the actual kernel .config so genkernel knows
  # which drivers are built-in vs modules; the kernel-step build uses
  # --no-clean/--no-mrproper and ran before the config was finalized with
  # olddefconfig, so regenerating here is the authoritative copy.
  genkernel --no-clean --no-mrproper --kernel-config=/usr/src/linux/.config initramfs

  # rEFInd auto-detects vmlinuz but misses genkernel's initramfs naming
  # (the version infix breaks its heuristics), so without this file it
  # boots the kernel bare and panics at root mount.
  #
  # acpi_osi=   : stop Apple firmware activating Mac-specific ACPI paths
  #               that conflict with Linux power management.
  # pcie_aspm=off : PCIe power management causes spurious hangs on Apple EFI.
  # NOTE: nomodeset is intentionally absent — it would disable i915 KMS and
  #       kill the DRI render node, breaking Wayland compositors like niri.
  #       Early boot may flicker while i915 initialises; that is normal.
  KVER=$(basename "$(readlink -f /usr/src/linux)" | sed 's/^linux-//')
  BASEVER=${KVER%%-gentoo*}   # upstream version only, e.g. 6.18.42
  INITRAMFS=$(ls /boot/initramfs-*"${KVER}"* 2>/dev/null | head -1 | sed 's|/boot/||')
  ROOT_UUID=$(blkid -s UUID -o value /dev/sda3)
  if [[ -n "$INITRAMFS" && -n "$ROOT_UUID" ]]; then
    # i915.enable_psr=0  : panel self-refresh causes display glitches on
    #                      Haswell (Intel HD 5000) -- must be off.
    # i915.enable_dc=0   : display power-gating, same Haswell quirk family.
    # The first field is the rEFInd menu label — the custom kernel's name.
    printf '"gentoo %s legend"  "ro root=UUID=%s initrd=/boot/%s rootfstype=ext4 acpi_osi= pcie_aspm=off i915.enable_psr=0 i915.enable_dc=0"\n' \
      "$BASEVER" "$ROOT_UUID" "$INITRAMFS" > /boot/refind_linux.conf
  fi

  # OpenRC init script for seatd (the ebuild may not install one).
  SEATD_BIN=$(command -v seatd 2>/dev/null || echo /usr/bin/seatd)
  if [[ ! -f /etc/init.d/seatd ]]; then
    cat > /etc/init.d/seatd << EOF
#!/sbin/openrc-run
name="seatd"
description="Seat management daemon"
command="$SEATD_BIN"
command_args="-g seat"
command_background="yes"
pidfile="/run/\${RC_SVCNAME}.pid"
EOF
    chmod +x /etc/init.d/seatd
  fi

  # Services
  rc-update add seatd        default
  rc-update add NetworkManager default
  rc-update add bluetooth       default
  rc-update add dbus            default
  rc-update add elogind         default
  rc-update add acpid           default
  rc-update add tlp             default
  mark_step finalize
fi

header "Done. The Hardened Kingdom of Legend is built."
echo -e "\nPer-phase timings: $TIMING_LOG"
cat "$TIMING_LOG"
CHROOT_EOF

# ── Execution ─────────────────────────────────────────────────────────────────
chmod +x /mnt/gentoo/tmp/inside.sh
mount --types proc proc /mnt/gentoo/proc
mount --rbind /sys /mnt/gentoo/sys
mount --make-rslave /mnt/gentoo/sys
mount --rbind /dev /mnt/gentoo/dev
mount --make-rslave /mnt/gentoo/dev
mount --bind /run /mnt/gentoo/run
chroot /mnt/gentoo /usr/bin/env ENABLE_WD40="$ENABLE_WD40" PRIV_ESC="$PRIV_ESC" /tmp/inside.sh
sync
echo -e "${GREEN}Reboot now: umount -R /mnt/gentoo && reboot${NC}"
