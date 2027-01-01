#!/bin/sh
# Brings GTK's headers into the package, where Blood looks for them. Without them Kiln is built all the same, but has no
# window. Run it once on Linux, with GTK 4.14 or newer and libadwaita 1.5 or newer and their headers installed; build.sh
# does it by itself.
set -e
cd "$(dirname "$0")/.."
to=native/gnome/sys
mkdir -p $to
for d in $(pkg-config --cflags-only-I libadwaita-1 | sed 's/-I//g'); do
    case $d in
        */libadwaita-1 | */gtk-4.0 | */pango-1.0 | */glib-2.0 | */glib-2.0/include | */harfbuzz | */cairo | */gdk-pixbuf-2.0 | */graphene-1.0 | */graphene-1.0/include) cp -RL "$d/." $to/ ;;
    esac
done
