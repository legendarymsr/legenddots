# wwm — build with `make`; install with `make install` (PREFIX=$HOME/.local ok).
# Needs wlroots 0.20, wayland, xkbcommon, xcb, wayland-protocols.

PREFIX ?= /usr/local
PKGS    = wlroots-0.20 wayland-server xkbcommon xcb xcb-randr
SCANNER = $(shell pkg-config --variable=wayland_scanner wayland-scanner)
PROTO   = $(shell pkg-config --variable=pkgdatadir wayland-protocols)

CFLAGS += -std=gnu11 -Os -Wall -Wextra -Wno-unused-parameter -DWLR_USE_UNSTABLE -I. \
          $(shell pkg-config --cflags $(PKGS))
LDLIBS += $(shell pkg-config --libs $(PKGS))

all: wwm compile_flags.txt

wwm: wwm.c xdg-shell-protocol.h
	$(CC) $(CFLAGS) -o $@ wwm.c $(LDLIBS)

xdg-shell-protocol.h:
	$(SCANNER) server-header $(PROTO)/stable/xdg-shell/xdg-shell.xml $@

# tells clangd where the wlroots/wayland headers live
compile_flags.txt: Makefile
	printf '%s\n' $(CFLAGS) > $@

install: wwm
	install -Dm755 wwm $(DESTDIR)$(PREFIX)/bin/wwm

clean:
	rm -f wwm xdg-shell-protocol.h compile_flags.txt

.PHONY: all install clean
