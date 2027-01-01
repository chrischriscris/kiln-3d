#!/bin/sh
# Builds Kiln.app next to the package: the same program as `kiln`, with an icon and the examples.
set -e
cd "$(dirname "$0")/.."
app=Kiln.app
blood build -o kiln
rm -rf $app
mkdir -p $app/Contents/MacOS $app/Contents/Resources/Examples
cp kiln $app/Contents/MacOS/kiln
cp mac/Info.plist $app/Contents/
cp mac/Kiln.icns $app/Contents/Resources/
# The same for other computers that films can be made on.
for f in kiln-linux-x86_64 kiln-linux-aarch64; do
    [ -n "$(find src native package.blood -newer $f 2>/dev/null | head -1)" ] || [ ! -e $f ] && old=1
done
if [ -n "$old" ]; then
    if docker info >/dev/null 2>&1; then ./linux/build.sh; else echo "the programs for Linux are older than this one: start Docker and run this again" >&2; fi
fi
for f in kiln-linux-*; do if [ -e "$f" ]; then cp "$f" $app/Contents/Resources/; else echo "without the programs for Linux: see linux/build.sh" >&2; fi; done
for f in examples/*.json; do
    n=$(basename "$f" .json)
    cp "$f" $app/Contents/Resources/Examples/
    # The picture of an example only changes along with it.
    if [ ! examples/"$n".jpg -nt "$f" ]; then
        ./kiln render "$f" -o examples/"$n".png --draft >/dev/null
        sips -Z 720 -s format jpeg examples/"$n".png --out examples/"$n".jpg >/dev/null
        rm examples/"$n".png
    fi
    cp examples/"$n".jpg $app/Contents/Resources/Examples/
done
codesign --force --sign - $app
echo "$app"
