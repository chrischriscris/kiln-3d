"""How long physics takes, against Blender's: a wall of bricks and a ball that flies into it, for 6 seconds.

    python3 bench/falls.py [BLENDER]

Both get the same wall, bench/scenes/wall.json, and Blender does it with its own settings.
"""
import json, os, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
SCENE = os.path.join(HERE, "scenes", "wall.json")

if "bpy" in sys.modules or "--inside" in sys.argv:
    import bpy
    doc = json.load(open(SCENE))
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    bpy.ops.rigidbody.world_add()
    s.rigidbody_world.collection = bpy.data.collections.new("falls")
    frames = int(doc["render"]["duration"] * doc["render"]["fps"])
    s.render.fps = doc["render"]["fps"]
    s.frame_end = s.rigidbody_world.point_cache.frame_end = frames + 1

    def add(mesh, name, at, size, body, kind):
        o = bpy.data.objects.new(name, mesh)
        o.location, o.scale = at, size
        s.collection.objects.link(o)
        s.rigidbody_world.collection.objects.link(o)
        b = o.rigid_body
        b.type = "ACTIVE" if body else "PASSIVE"
        b.collision_shape = kind
        b.friction = 0.6
        if body:
            b.mass = body["mass"]
        return o

    bpy.ops.mesh.primitive_cube_add(size=1)
    cube = bpy.context.object.data
    bpy.data.objects.remove(bpy.context.object)
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.5)
    ball = bpy.context.object.data
    bpy.data.objects.remove(bpy.context.object)
    for o in doc["objects"]:
        if o["shape"] == "plane":
            add(cube, o["name"], (0, 0, -0.5), (o["scale"], o["scale"], 1), None, "BOX")
        elif o["shape"] == "sphere":
            b = add(ball, o["name"], o["position"], [o["scale"]] * 3, o["physics"], "SPHERE")
            # Blender throws things by their keys: it is led for two frames and then let go.
            v, fps = o["physics"]["velocity"], s.render.fps
            for f in (1, 2, 3):
                b.location = [p + q * (f - 1) / fps for p, q in zip(o["position"], v)]
                b.keyframe_insert("location", frame=f)
                b.rigid_body.kinematic = f < 3
                b.rigid_body.keyframe_insert("kinematic", frame=f)
        else:
            n, gap = o["repeat"]["count"], o["repeat"]["spacing"]
            for x in range(n[0]):
                for y in range(n[1]):
                    for z in range(n[2]):
                        at = [p + (i - (m - 1) / 2) * g for p, i, m, g in zip(o["position"], (x, y, z), n, gap)]
                        add(cube, f"{x}.{y}.{z}", at, o["scale"], o["physics"], "BOX")
    t = time.time()
    for f in range(1, frames + 2):
        s.frame_set(f)
    took = time.time() - t
    tops = [o.matrix_world.translation.z for o in s.rigidbody_world.collection.objects if o.name.count(".") == 2]
    print("BLENDER", json.dumps({"seconds": round(took, 2), "above 1 m at the end": sum(z > 1 for z in tops), "of": len(tops)}))
else:
    kiln = os.path.join(HERE, "..", "kiln")
    t = time.time()
    subprocess.run([kiln, "check", SCENE], check=True, capture_output=True)
    print("KILN   ", json.dumps({"seconds": round(time.time() - t, 2)}))
    blender = sys.argv[1] if len(sys.argv) > 1 else "/Applications/Blender.app/Contents/MacOS/Blender"
    out = subprocess.run([blender, "-b", "--factory-startup", "--python", os.path.abspath(__file__), "--", "--inside"], capture_output=True, text=True)
    print(next((l for l in out.stdout.splitlines() if l.startswith("BLENDER")), out.stdout[-2000:] + out.stderr[-2000:]))
