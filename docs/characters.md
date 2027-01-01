# Characters

A `.glb` brings its mesh, materials, textures, bones, clips and morphs (shape keys, blend shapes).

    "meshes": {"hero": {"file": "hero.glb"}},
    "objects": [{"name": "hero", "shape": "hero", "anchor": "bottom", "clip": "walk",
                 "bones": {"head": {"rotation": [20, 0, 0]}}}],
    "animate": {"objects.hero.blend.wave": {"2s": 0, "2.4s": 1},
                "objects.hero.bones.left_arm.rotation": {"0s": [0, 0, 0], "1s": [0, 70, 0]}}

Bones have plain names whatever tool made them (`mixamorig:LeftArm` and `arm.L` are `left_arm`), and turn
in the character's own directions: x bends forward, y tips to its left, z turns to its left.
Morphs have plain names as well (`mouthSmile_L` is `left_mouth_smile`), and one name moves every mesh that has it.
`"without": ["Backpack"]` on an object leaves out pieces of a `.glb`, and `"only": ["Backpack"]` shows nothing else, so a piece can be a
thing of its own. `kiln inspect hero.glb` lists its `pieces`.
Not supported yet: compressed files (Draco, meshopt), `.gltf` and `.fbx`.
