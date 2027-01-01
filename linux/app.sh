#!/bin/sh
# Packs Kiln for Linux with its icon, the examples and an entry among the apps, as kiln-x86_64.tar.gz and
# kiln-aarch64.tar.gz next to the package. On the other side: tar xzf kiln-x86_64.tar.gz && kiln-x86_64/install.sh
set -e
cd "$(dirname "$0")/.."
./linux/build.sh
out=$(mktemp -d)
for kind in x86_64 aarch64; do
    to=$out/kiln-$kind
    mkdir -p "$to/bin" "$to/share/kiln/Examples" "$to/share/applications" "$to/share/icons/hicolor/512x512/apps"
    cp kiln-linux-$kind "$to/bin/kiln"
    cp linux/install.sh "$to/"
    cp linux/org.kiln.Kiln.desktop "$to/share/applications/"
    cp linux/org.kiln.Kiln.png "$to/share/icons/hicolor/512x512/apps/"
    for f in examples/*.json; do
        cp "$f" "$to/share/kiln/Examples/"
        # mac/app.sh makes these pictures. Without them the examples only have their names.
        p=${f%.json}.jpg
        if [ -e "$p" ]; then cp "$p" "$to/share/kiln/Examples/"; else echo "without a picture of $f" >&2; fi
    done
    COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata -czf kiln-$kind.tar.gz -C "$out" kiln-$kind
    echo "kiln-$kind.tar.gz"
done
rm -r "$out"
