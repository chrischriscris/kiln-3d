#!/bin/sh
# Compiles the kernel for Vulkan. Run it after changing kernel.slang, and keep kernel.spv with the source.
# Needs slangc, from https://github.com/shader-slang/slang/releases: SLANGC=/path/to/slangc native/build_vulkan.sh
# With --check, only says whether kernel.spv is up to date.
set -e
cd "$(dirname "$0")"
sum="// kernel.slang $(cat shared.h kernel.slang | cksum)"
if [ "$1" = --check ]; then grep -q "$sum" kernel_spv.h && echo "kernel.spv is up to date" || { echo "kernel.slang changed: run native/build_vulkan.sh"; exit 1; }; exit; fi
slangc=${SLANGC:-slangc}
# Some kernels are only for Metal so far. They are gone once the parts for it are left out, and `vulkan.c` has to do without them.
here=$("$slangc" -E kernel.slang | tr -d ' ')
entries=""
for e in ${ENTRIES:-$(grep -o '[a-zA-Z]*Main' shared.h)}; do
    case "$here" in *"void$e("*) entries="$entries -entry $e -stage compute"; continue ;; esac
    name=$(sed -n "s/.*X(\([A-Z_]*\), $e).*/\1/p" shared.h)
    if [ -z "$name" ] || grep -qw "$name" vulkan.c; then echo "$e is only for Metal, but vulkan.c needs it"; exit 1; fi
done
[ -n "$entries" ] || { echo "none of these are for Vulkan"; exit 1; }
[ -n "$ENTRIES" ] || entries="$entries -entry cornerMain -stage vertex -entry seenMain -stage fragment"
# -O1, because -O3 takes loads from buffers apart, which made rays a quarter slower on Intel
# graphics and half as fast on Apple's.
# 39001: entry points use the same bindings, each its own way. 41035: variables that only look unset.
"$slangc" kernel.slang $entries -target spirv -profile spirv_1_5 -O1 -fvk-use-scalar-layout -fvk-use-entrypoint-name -warnings-disable 39001,41035 -o kernel.spv
# Compilers don't notice when an embedded file changes, but they do notice this.
printf '// Written by build_vulkan.sh.\n%s\n// kernel.spv %s\n' "$sum" "$(cksum < kernel.spv)" > kernel_spv.h
