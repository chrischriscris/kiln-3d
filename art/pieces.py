#!/usr/bin/env python3
# The small pictures beside "Add", made by Kiln itself: ./art/pieces.py, after ./mac/app.sh. Writes native/pieces.h.
import json, math, os, subprocess, tempfile
clay={"color":"#d9663a","roughness":0.42}
def S(objs,mats={},extra={},look=[0,0,0.5],far=1.0):
    d={"render":{"width":192,"height":192,"samples":256,"transparent":True,"exposure":0.25,"tonemap":"agx"},
    "environment":{"color":[0.62,0.62,0.66],"top_color":[1.0,1.0,1.0],"strength":0.62},
    "materials":{"clay":clay,**mats},
    "lights":[{"name":"k","type":"sun","direction":[0.75,0.62,-0.95],"power":3.0,"angle":12}],
    "camera":{"position":[1.9*far*1.6,-2.9*far*1.6,look[2]+1.75*far*1.6],"look_at":look,"fov":19},"objects":objs}
    d.update(extra); return d
o=lambda shape,m="clay",**k:{"name":shape,"shape":shape,"material":m,**k}
T={
 'box':S([o("box",position=[0,0,0.5],scale=0.92)]),
 'ball':S([o("sphere",position=[0,0,0.5],scale=1.12)]),
 'cylinder':S([o("cylinder",position=[0,0,0.5],scale=[0.9,0.9,1.0])]),
 'cone':S([o("cone",position=[0,0,0.5],scale=[1.2,1.2,1.1])]),
 'ring':S([o("torus",position=[0,0,0.5],scale=1.36)],look=[0,0,0.5]),
}
def along(t,a=38):  # a place on the pencil's axis, tilted around y
    r=math.radians(a); return [round(math.sin(r)*t,4),0,round(0.52+math.cos(r)*t,4)]
R=[0,38,0]
def p(name,shape,m,t,**k): return {"name":name,"shape":shape,"material":m,"position":along(t),"rotation":R,**k}
T['light']=S([{"name":"glass","shape":"sphere","material":"glow","position":[0,0,0.66],"scale":0.82},
  {"name":"neck","shape":"cylinder","material":"brass","position":[0,0,0.2],"scale":[0.36,0.36,0.3]},{"name":"foot","shape":"cylinder","material":"dark","position":[0,0,0.03],"scale":[0.24,0.24,0.1]}],
  {"glow":{"color":"#ffd98a","roughness":0.3,"emission":"#ffca66","emission_strength":0.75},"brass":{"color":"#b9bcc2","roughness":0.35},"dark":{"color":"#55585e","roughness":0.5}},look=[0,0,0.52])
T['draw']=S([p("wood","cylinder","paint",0.12,scale=[0.24,0.24,0.86]),p("band","cylinder","metal",0.60,scale=[0.25,0.25,0.1]),p("rubber","cylinder","pink",0.71,scale=[0.23,0.23,0.14]),
  {"name":"tip","shape":"cone","material":"bare","position":along(-0.455),"rotation":[0,38+180,0],"scale":[0.24,0.24,0.3]},{"name":"lead","shape":"cone","material":"dark","position":along(-0.575),"rotation":[0,38+180,0],"scale":[0.085,0.085,0.1]}],
  {"paint":{"color":"#f0a01e","roughness":0.4},"metal":{"color":"#c3c6cc","roughness":0.3},"pink":{"color":"#e08a80","roughness":0.6},"bare":{"color":"#ecd3a8","roughness":0.7},"dark":{"color":"#3b3d42","roughness":0.5}})
T['text']=S([{"name":"t","shape":"aa","material":"clay","position":[0,0,0.05],"rotation":[0,0,22]}],extra={"meshes":{"aa":{"drawing":[{"name":"w","shape":"text","text":"Aa","font":"bold","size":1.28,"depth":0.32}]}}},look=[0,0,0.5])
T['draw']['camera']['fov']=14.5; T['light']['camera']['fov']=17.5

here = os.path.dirname(os.path.abspath(__file__)) + "/.."
out = ["// Made by art/pieces.py. PNG files, 112 pixels across.", "#pragma once", "#include <stdint.h>"]
with tempfile.TemporaryDirectory() as t:
    for k, v in T.items():
        v["render"].update(width=112, height=112, samples=512)
        json.dump(v, open(f"{t}/{k}.json", "w"))
        subprocess.run([here + "/kiln", "render", f"{t}/{k}.json", "-o", f"{t}/{k}.png"], check=True, stdout=subprocess.DEVNULL)
        b = open(f"{t}/{k}.png", "rb").read()
        out.append(f"static const uint8_t PIECE_{k.upper()}[] = {{" + ",".join(map(str, b)) + "};")
open(here + "/native/pieces.h", "w").write("\n".join(out) + "\n")
