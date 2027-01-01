#!/bin/sh
# Renders SCENE with both programs and prints how they differ: bench/run.sh scene.json OUTDIR SAMPLES [kiln options]
set -e
scene=$1; out=$2/$(basename "$1" .json); n=$3; shift 3
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
here=$(dirname "$0")
"$here/../kiln" render "$scene" -o "$out.pfm" --samples "$n" --set render.denoise=false "$@" > "$out.report.json"
"$blender" -b --factory-startup -P "$here/blender_scene.py" -- "$scene" "$out.report.json" "$out.exr" "$n" 2>&1 | grep -E "RENDER_SEC|Error|Trace" || true
python3 -c "import json;r=json.load(open('$out.report.json'));print('KILN', r['seconds'], 'noise', r['noise'])"
"$blender" -b --factory-startup -P "$here/compare.py" -- "$out.pfm" "$out.exr" 2>&1 | grep -E "RATIO|\[|Error"
