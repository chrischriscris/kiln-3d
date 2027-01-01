"""Prints how two linear images differ. blender -b -P bench/compare.py -- a b   (.exr or .pfm)"""
import sys
import numpy as np


def load(path):
    if path.endswith(".pfm"):
        with open(path, "rb") as f:
            assert f.readline() == b"PF\n"
            w, h = map(int, f.readline().split())
            f.readline()
            return np.frombuffer(f.read(), "<f4").reshape(h, w, 3).astype(np.float64)
    import bpy
    im = bpy.data.images.load(path)
    im.colorspace_settings.name = "Non-Color"
    a = np.empty(im.size[0] * im.size[1] * 4, np.float32)
    im.pixels.foreach_get(a)
    return a.reshape(im.size[1], im.size[0], 4)[:, :, :3].astype(np.float64)


def compare(a, b):
    """Mean brightness ratio, and mean relative error per pixel."""
    lum = [0.2126, 0.7152, 0.0722]
    la, lb = a @ lum, b @ lum
    return la.mean() / lb.mean(), (np.abs(la - lb) / (lb + 0.1)).mean()


if __name__ == "__main__":
    a, b = map(load, sys.argv[sys.argv.index("--") + 1:][:2])
    print("MEAN_RATIO %.4f  ERROR %.4f  RGB_RATIO %s" % (*compare(a, b), (a.mean((0, 1)) / b.mean((0, 1))).round(4)))
    n = 8
    h, w = a.shape[0] // n * n, a.shape[1] // n * n
    t = lambda x: x[:h, :w].mean(2).reshape(n, h // n, n, w // n).mean((1, 3))
    print((t(a) / t(b))[::-1].round(3))
