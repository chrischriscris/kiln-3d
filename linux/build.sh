#!/bin/sh
# Builds Kiln for Linux with Docker, as kiln-linux-x86_64 and kiln-linux-aarch64 next to the package. `kiln` takes them
# along to other computers, and so does Kiln.app.
set -e
cd "$(dirname "$0")/.."
docker build -q -t kiln-build linux >/dev/null
docker run --rm -v kiln-build:/root/.cache -v "$PWD":/kiln:ro -v "$PWD":/out kiln-build sh -ec '
    mkdir /w
    cp -r /kiln/src /kiln/native /kiln/package.blood /kiln/package.lock /w
    cp -r /kiln/linux /w
    cd /w
    sh linux/headers.sh
    blood pkg fetch
    for kind in x86_64 aarch64; do blood build --target $kind-unknown-linux-gnu -o /out/kiln-linux-$kind; done'
