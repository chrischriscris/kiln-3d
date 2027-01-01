"""Races Kiln against Cycles on the GPU: python3 bench/race.py scene.json OUTDIR SAMPLES

Both render the scene twice with different seeds. Half the difference between those two images is
noise, so this needs no reference image. "Equal noise" scales Kiln's render time to Cycles' noise level.
"""
import json, os, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
KILN = os.path.join(HERE, "..", "kiln")
BLENDER = os.environ.get("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender")
scene, out, n = sys.argv[1], sys.argv[2], sys.argv[3]
base = os.path.join(out, os.path.basename(scene)[:-5])


def run(cmd, **env):
    t = time.time()
    r = subprocess.run(["/usr/bin/time", "-l", *cmd], capture_output=True, text=True, env={**os.environ, **env})
    wall = time.time() - t
    if r.returncode:
        sys.exit(r.stdout + r.stderr)
    peak = next(int(l.split()[0]) for l in r.stderr.splitlines() if "maximum resident" in l)
    return wall, peak / 1e6, r.stdout


def noise(ext):
    r = subprocess.run([BLENDER, "-b", "--factory-startup", "-P", f"{HERE}/compare.py", "--", f"{base}.0{ext}", f"{base}.1{ext}"], capture_output=True, text=True)
    line = next(l for l in r.stdout.splitlines() if "ERROR" in l)
    return float(line.split("ERROR")[1].split()[0]) / 2 ** 0.5


rows = {}
for seed in "01":
    wall, peak, text = run([KILN, "render", scene, "-o", f"{base}.{seed}.pfm", "--samples", n, "--set", f"render.seed={seed}", "--set", "render.denoise=false"])
    open(f"{base}.json.report", "w").write(text)
    r = json.loads(text)
    rows["kiln"] = (wall, r["seconds"]["render"], peak, r)
for seed in "01":
    wall, peak, text = run([BLENDER, "-b", "--factory-startup", "-P", f"{HERE}/blender_scene.py", "--", scene, f"{base}.json.report", f"{base}.{seed}.exr", n], KILN_SEED=seed)
    rows["cycles"] = (wall, float(text.split("RENDER_SECONDS")[1].split()[0]), peak, None)
nk, nc = noise(".pfm"), noise(".exr")
k, c = rows["kiln"], rows["cycles"]
print(f"{os.path.basename(scene)}: {n} samples, {k[3]['triangles']} triangles; Kiln load {k[3]['seconds']['load']} s")
print(f"  kiln    whole run {k[0]:6.2f} s   render {k[1]:6.2f} s   noise {nk:.4f}   memory {k[2]:5.0f} MB")
print(f"  cycles  whole run {c[0]:6.2f} s   render {c[1]:6.2f} s   noise {nc:.4f}   memory {c[2]:5.0f} MB")
print(f"  equal noise: Kiln renders {c[1] / (k[1] * (nk / nc) ** 2):.1f}x as fast; whole run {c[0] / k[0]:.1f}x at equal samples")
