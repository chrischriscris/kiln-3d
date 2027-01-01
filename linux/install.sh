#!/bin/sh
# Puts Kiln where Linux looks for programs of one's own, ~/.local, or in the folder that is named. `./install.sh remove`
# takes it away again. Scenes in ~/Kiln stay.
set -e
cd "$(dirname "$0")"
[ "$1" = remove ] && { gone=1; shift; }
to=${1:-$HOME/.local}
if [ -n "$gone" ]; then
    rm -f "$to/bin/kiln" "$to/share/applications/org.kiln.Kiln.desktop" "$to/share/icons/hicolor/512x512/apps/org.kiln.Kiln.png"
    rm -rf "$to/share/kiln/Examples"
    echo "Kiln is gone from $to"
    exit
fi
mkdir -p "$to/bin" "$to/share"
# A running Kiln keeps the file it was started from.
cp bin/kiln "$to/bin/kiln.new" && mv -f "$to/bin/kiln.new" "$to/bin/kiln"
cp -R share/. "$to/share/"
sed -i "s|^Exec=kiln|Exec=\"$to/bin/kiln\"|" "$to/share/applications/org.kiln.Kiln.desktop"
command -v update-desktop-database >/dev/null && update-desktop-database -q "$to/share/applications" || true
command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -qtf "$to/share/icons/hicolor" 2>/dev/null || true
echo "Kiln is in $to; you find it among your apps"
