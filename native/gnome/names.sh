#!/bin/sh
# Writes names.h: every function of GTK and its libraries that the window calls. Run it after calling one that is new, on
# Linux with GTK's headers, or from a Mac in the container of linux/build.sh.
set -e
cd "$(dirname "$0")"
out=$(mktemp -d)
flags="-std=gnu11 -w $(pkg-config --cflags libadwaita-1)"
for f in *.c; do [ $f = stubs.c ] || clang $flags -c -O1 $f -o "$out/$f.o"; done
nm -u "$out"/*.o | awk 'NF == 2 {print $2}' | grep -E '^_?(adw|gtk|gdk|gsk|g|pango|cairo|graphene)_' | sort -u | awk '{print "X(" NR - 1 ", " $0 ")"}' > "$out/names.h"
{ echo "// Written by names.sh."; cat "$out/names.h"; } > names.h
echo "$(grep -c X names.h) functions"
