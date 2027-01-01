"""Writes src/letters.blood, which has Kiln's own fonts in it: python pack.py FOLDER, with sans.ttf and so on in the folder.

Each was made from its original with fonttools: `fonttools varLib.instancer` for one weight, then
`pyftsubset --layout-features=kern --no-hinting --desubroutinize --drop-tables+=DSIG,GSUB,GDEF,STAT,meta` for Latin letters."""
import base64, sys, textwrap, zlib

names = ["sans", "bold", "serif", "mono", "hand", "round", "poster", "pixel"]
out = ["/// Kiln's own fonts, packed. Made by `fonts/pack.py`; `fonts/README.md` says where they are from.", "namespace kiln", "",
       "pub const FONTS: [str; %d] = [%s]" % (len(names), ", ".join('"%s"' % n for n in names)), ""]
for n in names:
    data = open(f"{sys.argv[1]}/{n}.ttf", "rb").read()
    text = base64.b64encode(zlib.compress(data, 9)).decode()
    out.append('const FONT_%s: str = "%s"' % (n.upper(), text))
out += ["", "/// One of them, still packed.", "pub fn packed_font(which: u64) -> str {",
        "    match which {"] + ["        %d => FONT_%s" % (i, n.upper()) for i, n in enumerate(names)] + ['        _ => ""', "    }", "}", ""]
open("src/letters.blood", "w").write("\n".join(out))
