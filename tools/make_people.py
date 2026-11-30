"""make_people.py: the people who wait at the stops (plan 011), as small game meshes the mod places with TSStatic.

    python -I -X utf8 tools/make_people.py              writes mod/art/shapes/earthBusRoutes/*.dae and people.materials.json
    python -I -X utf8 tools/make_people.py --preview P  also draws every model side by side into the PNG P (a check, not shipped)

The game ships no person that can stand in the world as a static object: the walking mode's character
(vehicles/common/unicycle/unicycle.dae) holds the snowman, the debug ball and the character in one file (a TSStatic shows all
of them at once) and its materials load only with the vehicle; the Italy map's human_scale_190.dae is a grey scale figure whose
material exists only on that map. So these are our own, made here from boxes and cylinders (no third-party art: the licence
is the mod's own).

Each model stands on the ground at its origin, Z up, facing +Y (the road, when the mod turns it). Low poly on purpose (a few
hundred triangles; a stop shows at most 25 of them) with a second, cruder level of detail for the distance. Materials:
  ebr_pax_cloth     the coat or jacket: instanceDiffuse, so each figure gets its own colour from the TSStatic's instanceColor
  ebr_pax_trousers, ebr_pax_skin, ebr_pax_hair, ebr_pax_shoe, ebr_pax_metal, ebr_pax_tyre, ebr_pax_pram, ebr_pax_bag
Models: ebr_person_a (jacket and trousers), ebr_person_b (a long coat and a bag), ebr_child (a child, 1.25 m), ebr_wheelchair
(a person in a wheelchair), ebr_pram (a person with a pram), ebr_bike (a person with a bicycle).
"""
import json
import math
import os
import sys
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "mod", "art", "shapes", "earthBusRoutes")

# base colour, roughness, instance colour (the TSStatic's instanceColor tints it)
MATERIALS = {
    "ebr_pax_cloth": ((1.0, 1.0, 1.0), 0.8, True),
    "ebr_pax_trousers": ((0.10, 0.11, 0.14), 0.85, False),
    "ebr_pax_skin": ((0.72, 0.53, 0.42), 0.6, False),
    "ebr_pax_hair": ((0.12, 0.08, 0.05), 0.7, False),
    "ebr_pax_shoe": ((0.05, 0.05, 0.05), 0.6, False),
    "ebr_pax_metal": ((0.55, 0.57, 0.6), 0.45, False),
    "ebr_pax_tyre": ((0.03, 0.03, 0.03), 0.9, False),
    "ebr_pax_pram": ((0.16, 0.2, 0.32), 0.7, False),
    "ebr_pax_bag": ((0.32, 0.2, 0.12), 0.65, False),
}


def add(a, b): return (a[0] + b[0], a[1] + b[1], a[2] + b[2])
def sub(a, b): return (a[0] - b[0], a[1] - b[1], a[2] - b[2])
def mul(a, k): return (a[0] * k, a[1] * k, a[2] * k)
def cross(a, b): return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])
def dot(a, b): return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def norm(a):
    n = math.sqrt(dot(a, a))
    return mul(a, 1 / n) if n > 1e-12 else (0.0, 0.0, 1.0)


class Mesh:
    """Triangles per material, flat-shaded."""

    def __init__(self, segs=8):
        self.segs = segs
        self.p, self.n, self.tri = [], [], {}

    def face(self, mat, pts):
        """A planar polygon, counter-clockwise seen from its front, fanned."""
        nrm = norm(cross(sub(pts[1], pts[0]), sub(pts[2], pts[0])))
        k = len(self.p)
        for q in pts:
            self.p.append(q)
            self.n.append(nrm)
        t = self.tri.setdefault(mat, [])
        for i in range(1, len(pts) - 1):
            t.append((k, k + i, k + i + 1))

    def box(self, mat, c, half):
        cx, cy, cz = c
        hx, hy, hz = half
        v = lambda sx, sy, sz: (cx + sx * hx, cy + sy * hy, cz + sz * hz)
        for a, b, d, e in (((-1, -1, -1), (-1, -1, 1), (-1, 1, 1), (-1, 1, -1)),
                           ((1, -1, -1), (1, 1, -1), (1, 1, 1), (1, -1, 1)),
                           ((-1, -1, -1), (1, -1, -1), (1, -1, 1), (-1, -1, 1)),
                           ((-1, 1, -1), (-1, 1, 1), (1, 1, 1), (1, 1, -1)),
                           ((-1, -1, -1), (-1, 1, -1), (1, 1, -1), (1, -1, -1)),
                           ((-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1))):
            self.face(mat, [v(*a), v(*b), v(*d), v(*e)])

    def tube(self, mat, p0, p1, r0, r1=None, ry0=None, ry1=None, caps=True, segs=None):
        """A (tapered, elliptic) tube from p0 to p1: radii r0 -> r1 across, ry0 -> ry1 the other way (default round)."""
        segs = segs or self.segs
        r1 = r0 if r1 is None else r1
        ry0 = r0 if ry0 is None else ry0
        ry1 = r1 if ry1 is None else ry1
        ax = norm(sub(p1, p0))
        # the first radius across (x) where it can be (an upright tube: across the body, the second front to back), else
        # across y
        ref = (1.0, 0.0, 0.0) if abs(ax[0]) < 0.9 else (0.0, 1.0, 0.0)
        u = norm(sub(ref, mul(ax, dot(ref, ax))))
        w = norm(cross(ax, u))
        ring = lambda p, rx, ry: [add(p, add(mul(u, rx * math.cos(2 * math.pi * i / segs)), mul(w, ry * math.sin(2 * math.pi * i / segs))))
                                  for i in range(segs)]
        a, b = ring(p0, r0, ry0), ring(p1, r1, ry1)
        for i in range(segs):
            j = (i + 1) % segs
            self.face(mat, [a[i], a[j], b[j], b[i]])
        if caps:
            self.face(mat, list(b))
            self.face(mat, list(reversed(a)))

    def ellipsoid(self, mat, c, rx, ry, rz, segs=None, rings=None, top_only=False):
        segs = segs or self.segs
        rings = rings or max(3, segs // 2)
        lo = rings // 2 if top_only else 0
        pt = lambda i, j: (c[0] + rx * math.sin(math.pi * j / rings) * math.cos(2 * math.pi * i / segs),
                           c[1] + ry * math.sin(math.pi * j / rings) * math.sin(2 * math.pi * i / segs),
                           c[2] + rz * math.cos(math.pi * j / rings))
        for j in range(0, rings - lo):
            for i in range(segs):
                i2 = (i + 1) % segs
                q = [pt(i, j), pt(i, j + 1), pt(i2, j + 1), pt(i2, j)]
                if j == 0:
                    self.face(mat, [q[0], q[1], q[2]])
                elif j == rings - 1:
                    self.face(mat, [q[0], q[1], q[3]])
                else:
                    self.face(mat, q)

    def wheel(self, mat, c, r, width, segs=None):
        """A wheel turning about X (rolling along Y): a short tube across."""
        self.tube(mat, (c[0] - width / 2, c[1], c[2]), (c[0] + width / 2, c[1], c[2]), r, segs=segs or 12)

    def merge(self, other, offset=(0.0, 0.0, 0.0)):
        k = len(self.p)
        self.p += [add(q, offset) for q in other.p]
        self.n += list(other.n)
        for m, ts in other.tri.items():
            self.tri.setdefault(m, []).extend((a + k, b + k, c + k) for a, b, c in ts)
        return self

    def count(self):
        return sum(len(t) for t in self.tri.values())


# ---- the bodies --------------------------------------------------------------------------------------------------------

def person(h=1.0, coat=False, bag=False, arms_forward=0.0, seated=False, detail=True):
    """A standing person 1.75 m tall times h (or seated: thighs forward at seat height). arms_forward: hands this far ahead
    (pushing a pram)."""
    m = Mesh(8 if detail else 5)
    s = lambda v: v * h
    if seated:
        seat = s(0.5)
        for x in (-0.1, 0.1):
            m.tube("ebr_pax_trousers", (s(x), s(-0.02), seat), (s(x), s(0.42), seat), s(0.075), s(0.065))       # thighs
            m.tube("ebr_pax_trousers", (s(x), s(0.42), seat), (s(x), s(0.46), s(0.1)), s(0.06), s(0.05))         # shins
            m.box("ebr_pax_shoe", (s(x), s(0.52), s(0.06)), (s(0.05), s(0.11), s(0.04)))
        base = seat - s(0.85)                       # the upper body as if standing, lowered onto the seat
    else:
        for x in (-0.1, 0.1):
            m.box("ebr_pax_shoe", (s(x), s(0.03), s(0.035)), (s(0.05), s(0.12), s(0.035)))
            m.tube("ebr_pax_trousers", (s(x), 0.0, s(0.06)), (s(x), 0.0, s(0.88)), s(0.06), s(0.08), s(0.065), s(0.09))
        base = 0.0
    z = lambda v: base + s(v)
    if coat:                                      # a long coat from the knees, wider at the hem
        m.tube("ebr_pax_cloth", (0.0, 0.0, z(0.48)), (0.0, 0.0, z(1.42)), s(0.24), s(0.2), s(0.15), s(0.12))
    else:
        m.tube("ebr_pax_cloth", (0.0, 0.0, z(0.84)), (0.0, 0.0, z(1.42)), s(0.19), s(0.21), s(0.11), s(0.125))
    m.tube("ebr_pax_cloth", (0.0, 0.0, z(1.42)), (0.0, 0.0, z(1.48)), s(0.21), s(0.12), s(0.125), s(0.09))     # the shoulders
    for side in (-1, 1):
        sh = (side * s(0.235), 0.0, z(1.4))
        if arms_forward > 0:
            elbow = (side * s(0.24), s(arms_forward * 0.5), z(1.12))
            hand = (side * s(0.2), s(arms_forward), z(1.0))
        else:
            elbow = (side * s(0.27), s(0.02), z(1.12))
            hand = (side * s(0.28), s(0.03), z(0.84))
        m.tube("ebr_pax_cloth", sh, elbow, s(0.055), s(0.05))
        m.tube("ebr_pax_cloth", elbow, hand, s(0.05), s(0.045))
        m.ellipsoid("ebr_pax_skin", add(hand, (0.0, 0.0, -s(0.04))), s(0.04), s(0.04), s(0.055), segs=6, rings=4)
    m.tube("ebr_pax_skin", (0.0, 0.0, z(1.47)), (0.0, 0.0, z(1.55)), s(0.05), caps=False)
    m.ellipsoid("ebr_pax_skin", (0.0, s(0.01), z(1.65)), s(0.095), s(0.105), s(0.12))
    m.ellipsoid("ebr_pax_hair", (0.0, -s(0.01), z(1.67)), s(0.102), s(0.112), s(0.115), top_only=True)
    if bag:
        m.box("ebr_pax_bag", (s(0.3), s(0.02), z(0.86)), (s(0.03), s(0.13), s(0.1)))
        m.tube("ebr_pax_bag", (s(0.29), s(0.02), z(0.96)), (s(0.27), s(0.02), z(1.38)), s(0.012), segs=4)
    return m


def wheelchair(detail=True):
    m = person(seated=True, detail=detail)
    seat = 0.5
    m.box("ebr_pax_metal", (0.0, 0.18, seat - 0.04), (0.23, 0.24, 0.03))                   # the seat
    m.box("ebr_pax_metal", (0.0, -0.08, seat + 0.25), (0.22, 0.02, 0.25))                  # the back
    for x in (-0.29, 0.29):
        m.wheel("ebr_pax_tyre", (x, 0.05, 0.3), 0.3, 0.04, segs=14 if detail else 8)       # the big wheels
        m.wheel("ebr_pax_tyre", (x * 0.8, 0.5, 0.07), 0.07, 0.03, segs=8 if detail else 5)  # the castors
        m.tube("ebr_pax_metal", (x * 0.85, -0.1, seat + 0.5), (x * 0.85, -0.22, seat + 0.5), 0.015, segs=4)   # the handles
        m.tube("ebr_pax_metal", (x * 0.8, 0.45, 0.12), (x * 0.8, 0.45, seat - 0.05), 0.015, segs=4)
    return m


def pram(detail=True):
    m = person(arms_forward=0.38, detail=detail)
    m.box("ebr_pax_pram", (0.0, 0.85, 0.62), (0.2, 0.33, 0.15))                            # the basket
    m.ellipsoid("ebr_pax_pram", (0.0, 0.66, 0.8), 0.2, 0.17, 0.2, top_only=True)          # the hood
    m.tube("ebr_pax_metal", (-0.17, 0.4, 0.98), (0.17, 0.4, 0.98), 0.016, segs=5)            # the handle bar ...
    for x in (-0.17, 0.17):
        m.tube("ebr_pax_metal", (x, 0.4, 0.98), (x, 0.6, 0.5), 0.014, segs=4)              # ... down to the frame
        for y in (0.6, 1.1):
            m.wheel("ebr_pax_tyre", (x * 1.15, y, 0.13), 0.13, 0.03, segs=10 if detail else 6)
    return m


def bike(detail=True):
    m = person(detail=detail)
    x = 0.5                                     # the bicycle on the person's right, along Y
    r = 0.34
    for y in (-0.52, 0.52):
        m.wheel("ebr_pax_tyre", (x, y, r), r, 0.035, segs=16 if detail else 8)
    m.tube("ebr_pax_metal", (x, -0.52, r), (x, -0.05, 0.42), 0.018, segs=5)              # the chain stay
    m.tube("ebr_pax_metal", (x, -0.05, 0.42), (x, 0.42, 0.78), 0.02, segs=5)              # the down tube
    m.tube("ebr_pax_metal", (x, -0.12, 0.82), (x, 0.42, 0.82), 0.02, segs=5)              # the top tube
    m.tube("ebr_pax_metal", (x, -0.05, 0.42), (x, -0.14, 0.86), 0.02, segs=5)             # the seat tube
    m.tube("ebr_pax_metal", (x, -0.14, 0.86), (x, -0.52, r), 0.016, segs=5)              # the seat stay
    m.tube("ebr_pax_metal", (x, 0.42, 0.95), (x, 0.52, r), 0.02, segs=5)                  # the fork
    m.box("ebr_pax_tyre", (x, -0.16, 0.9), (0.06, 0.12, 0.025))                          # the saddle
    m.tube("ebr_pax_metal", (x - 0.26, 0.42, 0.98), (x + 0.26, 0.42, 0.98), 0.016, segs=5)  # the handlebar
    return m


MODELS = {
    "ebr_person_a": lambda d: person(detail=d),
    "ebr_person_b": lambda d: person(coat=True, bag=True, detail=d),
    "ebr_child": lambda d: person(h=0.7, detail=d),
    "ebr_wheelchair": wheelchair,
    "ebr_pram": pram,
    "ebr_bike": bike,
}


# ---- COLLADA ---------------------------------------------------------------------------------------------------------------

def _f(vals):
    return " ".join(f"{v:.4f}".rstrip("0").rstrip(".") if v else "0" for q in vals for v in q)


def _geom(gid, m, mats):
    n = len(m.p)
    blocks = "".join(
        f'<triangles count="{len(m.tri[k])}" material="{k}-mat">'
        f'<input semantic="VERTEX" source="#{gid}-v" offset="0"/>'
        f'<input semantic="NORMAL" source="#{gid}-n" offset="0"/>'
        f'<p>{" ".join(str(i) for t in m.tri[k] for i in t)}</p></triangles>\n' for k in mats if m.tri.get(k))
    acc = lambda sid, cnt: (f'<technique_common><accessor source="#{sid}-a" count="{cnt}" stride="3">'
                            '<param name="X" type="float"/><param name="Y" type="float"/><param name="Z" type="float"/>'
                            '</accessor></technique_common>')
    return (f'<geometry id="{gid}"><mesh>\n'
            f'<source id="{gid}-p"><float_array id="{gid}-p-a" count="{n * 3}">{_f(m.p)}</float_array>{acc(gid + "-p", n)}</source>\n'
            f'<source id="{gid}-n"><float_array id="{gid}-n-a" count="{n * 3}">{_f(m.n)}</float_array>{acc(gid + "-n", n)}</source>\n'
            f'<vertices id="{gid}-v"><input semantic="POSITION" source="#{gid}-p"/></vertices>\n'
            f'{blocks}</mesh></geometry>\n')


def write_dae(path, name, lods):
    """lods: [(size px, Mesh)], nearest first (the game's detail levels: a node name ending in its pixel size)."""
    mats = sorted({k for _, m in lods for k in m.tri})
    geoms, nodes = "", ""
    for size, m in lods:
        gid = f"{name}{size}-g"
        geoms += _geom(gid, m, mats)
        nodes += (f'<node id="{name}{size}" name="{name}{size}"><instance_geometry url="#{gid}"><bind_material><technique_common>'
                  + "".join(f'<instance_material symbol="{k}-mat" target="#{k}-mat"/>' for k in mats if m.tri.get(k))
                  + '</technique_common></bind_material></instance_geometry></node>\n')
    effects = "".join(f'<effect id="{k}-fx"><profile_COMMON><technique sid="common"><lambert><diffuse>'
                      f'<color>{" ".join(str(c) for c in MATERIALS[k][0])} 1</color></diffuse></lambert></technique></profile_COMMON></effect>\n'
                      for k in mats)
    materials = "".join(f'<material id="{k}-mat" name="{k}"><instance_effect url="#{k}-fx"/></material>\n' for k in mats)
    xml = f"""<?xml version="1.0" encoding="utf-8"?>
<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">
<asset><contributor><authoring_tool>earth-bus-routes tools/make_people.py</authoring_tool></contributor>
<unit meter="1" name="meter"/><up_axis>Z_UP</up_axis></asset>
<library_effects>
{effects}</library_effects>
<library_materials>
{materials}</library_materials>
<library_geometries>
{geoms}</library_geometries>
<library_visual_scenes><visual_scene id="scene" name="scene">
<node id="base00" name="base00"><node id="start01" name="start01">
{nodes}</node></node>
</visual_scene></library_visual_scenes>
<scene><instance_visual_scene url="#scene"/></scene>
</COLLADA>
"""
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(xml)


def write_materials(path):
    out = {}
    for k, (col, rough, inst) in MATERIALS.items():
        stage = {"baseColorFactor": [*col, 1.0], "metallicFactor": 0, "roughnessFactor": rough}
        if inst:
            stage["instanceDiffuse"] = True
        out[k] = {"name": k, "mapTo": k, "class": "Material", "version": 1.5,
                  "persistentId": str(uuid.uuid5(uuid.NAMESPACE_URL, "earth-bus-routes/" + k)),
                  "Stages": [stage, {}, {}, {}]}
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(out, fh, indent=2)
        fh.write("\n")


# ---- a look at them (no game needed) ---------------------------------------------------------------------------------------

def preview(path, meshes):
    """The models side by side, seen from the front-left and a little above, flat-shaded (painter's algorithm)."""
    from PIL import Image, ImageDraw
    W, H, scale = 260 * len(meshes), 520, 200
    img = Image.new("RGB", (W, H), (205, 214, 220))
    d = ImageDraw.Draw(img)
    yaw, pitch = math.radians(180 - 35), math.radians(12)          # from the front-left (the models face +Y)
    light = norm((-0.4, 0.6, 0.7))
    tint = {"ebr_pax_cloth": (0.75, 0.25, 0.2)}
    for k, (name, m) in enumerate(meshes):
        def proj(q):
            x = q[0] * math.cos(yaw) - q[1] * math.sin(yaw)
            y = q[0] * math.sin(yaw) + q[1] * math.cos(yaw)
            zz = q[2] * math.cos(pitch) - y * math.sin(pitch)
            depth = y * math.cos(pitch) + q[2] * math.sin(pitch)
            return (130 + 260 * k + x * scale, H - 40 - zz * scale, depth)
        tris = []
        for mat, ts in m.tri.items():
            col = tint.get(mat, MATERIALS[mat][0])
            for a, b, c in ts:
                pa, pb, pc = proj(m.p[a]), proj(m.p[b]), proj(m.p[c])
                nrm = m.n[a]
                shade = 0.35 + 0.65 * max(0.0, dot(nrm, light))
                tris.append(((pa[2] + pb[2] + pc[2]) / 3, [pa[:2], pb[:2], pc[:2]],
                             tuple(int(255 * min(1.0, ch * shade)) for ch in col)))
        for _, pts, col in sorted(tris, key=lambda x: -x[0]):
            d.polygon(pts, fill=col)
        d.text((130 + 260 * k - 40, 10), f"{name} {m.count()} tri", fill=(20, 20, 20))
    img.save(path)


def main():
    os.makedirs(OUT, exist_ok=True)
    write_materials(os.path.join(OUT, "people.materials.json"))
    shown = []
    for name, make in MODELS.items():
        near, far = make(True), make(False)
        write_dae(os.path.join(OUT, name + ".dae"), name, [(64, near), (10, far)])
        print(f"{name}.dae: {near.count()} / {far.count()} triangles")
        shown.append((name, near))
    if "--preview" in sys.argv:
        preview(sys.argv[sys.argv.index("--preview") + 1], shown)


if __name__ == "__main__":
    main()
