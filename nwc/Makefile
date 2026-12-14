# nwc — build with `make`; install with `make install` (PREFIX=$HOME/.local ok).
# Needs wlroots 0.20, wayland, xkbcommon, xcb, wayland-protocols.

PREFIX ?= /usr/local
PKGS    = wlroots-0.20 wayland-server xkbcommon xcb xcb-randr
SCANNER = $(shell pkg-config --variable=wayland_scanner wayland-scanner)
PROTO   = $(shell pkg-config --variable=pkgdatadir wayland-protocols)

CFLAGS += -std=gnu11 -Os -Wall -Wextra -Wno-unused-parameter -DWLR_USE_UNSTABLE -I. \
          $(shell pkg-config --cflags $(PKGS))
LDLIBS += $(shell pkg-config --libs $(PKGS))

all: nwc compile_flags.txt

nwc: nwc.c xdg-shell-protocol.h
	$(CC) $(CFLAGS) -o $@ nwc.c $(LDLIBS)

xdg-shell-protocol.h:
	$(SCANNER) server-header $(PROTO)/stable/xdg-shell/xdg-shell.xml $@

# tells clangd where the wlroots/wayland headers live
compile_flags.txt: Makefile
	printf '%s\n' $(CFLAGS) > $@

install: nwc
	install -Dm755 nwc $(DESTDIR)$(PREFIX)/bin/nwc

clean:
	rm -f nwc xdg-shell-protocol.h compile_flags.txt

.PHONY: all install clean
