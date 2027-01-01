"""Renders a Kiln scene with Cycles on the GPU, to compare the two.

blender -b --factory-startup -P bench/blender_scene.py -- scene.json camera.json out.exr samples
camera.json is a report printed by `kiln render`, so both programs use the same camera.
Set KILN_SAVE_OBJ=path to export a subdivided Suzanne instead of rendering.
"""
import json, math, os, sys, time
import bpy
from mathutils import Euler, Matrix, Vector

args = sys.argv[sys.argv.index("--") + 1:]
bpy.ops.wm.read_factory_settings(use_empty=True)

if "KILN_SAVE_OBJ" in os.environ:
    bpy.ops.mesh.primitive_monkey_add()
    mod = bpy.context.object.modifiers.new("s", "SUBSURF")
    mod.levels = int(args[0])
    bpy.ops.wm.obj_export(filepath=os.environ["KILN_SAVE_OBJ"], export_materials=False, forward_axis="Y", up_axis="Z")
    sys.exit()

path, report, out, samples = args[0], json.load(open(args[1])), args[2], int(args[3])
doc = json.load(open(path))
scene = bpy.context.scene


def rgb(c, default):
    c = default if c is None else c
    if isinstance(c, str):
        v = [int(c[i:i + 2], 16) / 255 for i in (1, 3, 5)]
        return [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in v]
    return c


mats = {}
for name, m in doc.get("materials", {}).items():
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    b = mat.node_tree.nodes["Principled BSDF"].inputs
    b["Base Color"].default_value = (*rgb(m.get("color"), [0.8] * 3), 1)
    b["Roughness"].default_value = m.get("roughness", 0.5)
    b["Metallic"].default_value = m.get("metallic", 0)
    b["Transmission Weight"].default_value = m.get("transmission", 0)
    b["IOR"].default_value = m.get("ior", 1.5)
    b["Emission Color"].default_value = (*rgb(m.get("emission"), [1] * 3), 1)
    b["Emission Strength"].default_value = m.get("emission_strength", 0)
    mats[name] = mat

meshes = {}


def mesh_for(shape):
    if shape in meshes:
        return meshes[shape]
    if shape == "plane":
        bpy.ops.mesh.primitive_plane_add(size=1)
    elif shape == "box":
        bpy.ops.mesh.primitive_cube_add(size=1)
    elif shape == "sphere":
        bpy.ops.mesh.primitive_ico_sphere_add(radius=0.5, subdivisions=6)
        bpy.ops.object.shade_smooth()
    else:
        f = doc["meshes"][shape]
        y = f.get("up", "z") == "y"
        bpy.ops.wm.obj_import(filepath=os.path.join(os.path.dirname(path), f["file"]),
                              forward_axis="NEGATIVE_Z" if y else "Y", up_axis="Y" if y else "Z")
        bpy.ops.object.shade_smooth()
    o = bpy.context.object
    meshes[shape] = o.data
    bpy.data.objects.remove(o)
    return meshes[shape]


for o in doc["objects"]:
    # One mesh copy per material: Cycles materials live on the mesh.
    me = mesh_for(o["shape"])
    key = (o["shape"], o["material"])
    if key not in meshes:
        meshes[key] = me.copy()
        meshes[key].materials.clear()
        meshes[key].materials.append(mats[o["material"]])
    me = meshes[key]
    s = o.get("scale", 1)
    s = s if isinstance(s, list) else [s] * 3
    rot = Euler([math.radians(a) for a in o.get("rotation", [0, 0, 0])], "XYZ").to_matrix().to_4x4()
    local = rot @ Matrix.Diagonal((*s, 1))
    pos = Vector(o.get("position", [0, 0, 0]))
    if o.get("anchor") == "bottom":
        pts = [local @ v.co for v in me.vertices]
        lo = Vector([min(p[i] for p in pts) for i in range(3)])
        hi = Vector([max(p[i] for p in pts) for i in range(3)])
        pos -= Vector(((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, lo.z))
    rep = o.get("repeat", {"count": [1, 1, 1], "spacing": [0, 0, 0]})
    n, d = rep["count"], rep["spacing"]
    for x in range(n[0]):
        for y in range(n[1]):
            for z in range(n[2]):
                ob = bpy.data.objects.new(o["name"], me)
                at = pos + Vector([(i - (c - 1) / 2) * g for i, c, g in zip((x, y, z), n, d)])
                ob.matrix_world = Matrix.Translation(at) @ local
                scene.collection.objects.link(ob)

for l in doc.get("lights", []):
    kind = {"sun": "SUN", "area": "AREA", "sphere": "POINT"}[l["type"]]
    li = bpy.data.lights.new("l", kind)
    li.color = rgb(l.get("color"), [1, 1, 1])
    li.energy = l.get("power", 100)
    ob = bpy.data.objects.new("l", li)
    scene.collection.objects.link(ob)
    if kind == "SUN":
        li.angle = math.radians(l.get("angle", 0.53))
        ob.rotation_euler = Vector(l.get("direction", [-0.4, 0.5, -1])).to_track_quat("-Z", "Y").to_euler()
    else:
        ob.location = l["position"]
    if kind == "AREA":
        li.shape = "RECTANGLE"
        li.size, li.size_y = l.get("size", [1, 1])
        ob.rotation_euler = (Vector(l.get("look_at", [0, 0, 0])) - Vector(l["position"])).to_track_quat("-Z", "Y").to_euler()
    if kind == "POINT":
        li.shadow_soft_size = l.get("radius", 0.1)

env = doc.get("environment", {})
k = env.get("strength", 1)
low = [c * k for c in rgb(env.get("color"), [0.5] * 3)]
high = [c * k for c in rgb(env.get("top_color"), None)] if "top_color" in env else low
w = bpy.data.worlds.new("w")
scene.world = w
w.use_nodes = True
nt = w.node_tree
bg = nt.nodes["Background"]
geo = nt.nodes.new("ShaderNodeTexCoord")
sep = nt.nodes.new("ShaderNodeSeparateXYZ")
mix = nt.nodes.new("ShaderNodeMix")
mix.data_type = "RGBA"
mix.clamp_factor = True
nt.links.new(geo.outputs["Generated"], sep.inputs[0])
root = nt.nodes.new("ShaderNodeMath")
root.operation = "SQRT"
nt.links.new(sep.outputs["Z"], root.inputs[0])
nt.links.new(root.outputs[0], mix.inputs[0])
mix.inputs[6].default_value = (*low, 1)
mix.inputs[7].default_value = (*high, 1)
nt.links.new(mix.outputs[2], bg.inputs[0])

r = doc.get("render", {})
scene.render.resolution_x, scene.render.resolution_y = r.get("width", 1280), r.get("height", 720)
c = report["camera"]
cam = bpy.data.cameras.new("c")
co = bpy.data.objects.new("c", cam)
scene.collection.objects.link(co)
scene.camera = co
cam.sensor_fit = "VERTICAL"
cam.angle = math.radians(c["fov"])
co.location = c["position"]
co.rotation_euler = (Vector(c["look_at"]) - Vector(c["position"])).to_track_quat("-Z", "Y").to_euler()

scene.render.engine = "CYCLES"
prefs = bpy.context.preferences.addons["cycles"].preferences
prefs.compute_device_type = "METAL"
prefs.get_devices()
for d in prefs.devices:
    d.use = d.type == "METAL"
cy = scene.cycles
cy.device = "GPU"
cy.samples = samples
cy.use_adaptive_sampling = False
cy.use_denoising = False
cy.max_bounces = cy.diffuse_bounces = cy.glossy_bounces = cy.transmission_bounces = r.get("max_bounces", 8)
cy.sample_clamp_indirect = r.get("clamp_indirect", 10)
cy.sample_clamp_direct = 0
cy.caustics_reflective = cy.caustics_refractive = True
cy.blur_glossy = 0
cy.pixel_filter_type = "BOX"
cy.seed = int(os.environ.get("KILN_SEED", "0"))
scene.view_settings.view_transform = "Raw"
scene.render.image_settings.file_format = "OPEN_EXR"
scene.render.image_settings.color_depth = "32"
scene.render.filepath = out
print("DEVICES", [d.name for d in prefs.devices if d.use], flush=True)
t = time.time()
bpy.ops.render.render(write_still=True)
print("RENDER_SECONDS", round(time.time() - t, 4), flush=True)
