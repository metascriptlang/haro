"""Builds assets/LucideIcons.ttf: the chrome glyphs Haro draws, cut from Lucide's font, the
working spinner's frames, Lucide's loader turned a step further each, and the agent marks,
drawn from LobeHub's static SVG icons, Haro's own terminal mark, and Lucide's server icon
outlined at its 2-unit stroke, because the Lucide font Haro cuts from has no server glyph.

usage: python3 -I scripts/iconFont.py <lucide-static/font/lucide.ttf> <icons-static-svg/icons> <out.ttf>
"""
import re
import sys
from math import cos, radians, sin
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.recordingPen import RecordingPen
from fontTools.pens.reverseContourPen import ReverseContourPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.subset import Options, Subsetter
from fontTools.svgLib.path import parse_path
from fontTools.ttLib import TTFont

LUCIDE = [0xE11D, 0xE13D, 0xE06D, 0xE06F, 0xE12A, 0xE154, 0xE181, 0xE0E2, 0xE1B2,
          0xE1BB, 0xE345, 0xE10A, 0xE077, 0xE226, 0xE098, 0xE439, 0xE113, 0xE11B]
AGENTS = {0xF500: "claudecode.svg", 0xF501: "codex.svg", 0xF502: "pi.svg"}
TERMINAL = 0xF503
TERMINAL_SVG = ('<path d="M5.5 3H18.5C20.43 3 22 4.57 22 6.5V17.5C22 19.43 20.43 21 18.5 21H5.5'
                'C3.57 21 2 19.43 2 17.5V6.5C2 4.57 3.57 3 5.5 3Z'
                'M6.3 8.4L7.7 7L12.7 12L7.7 17L6.3 15.6L9.9 12Z'
                'M13 15.2H18V17.2H13Z"/>')
SERVER = 0xF504
SERVER_SVG = ''.join(
    f'<path d="M4 {y - 1}H20A3 3 0 0 1 23 {y + 2}V{y + 6}A3 3 0 0 1 20 {y + 9}H4'
    f'A3 3 0 0 1 1 {y + 6}V{y + 2}A3 3 0 0 1 4 {y - 1}Z'
    f'M4 {y + 1}A1 1 0 0 0 3 {y + 2}V{y + 6}A1 1 0 0 0 4 {y + 7}H20'
    f'A1 1 0 0 0 21 {y + 6}V{y + 2}A1 1 0 0 0 20 {y + 1}Z'
    f'M6 {y + 3}A1 1 0 1 1 6 {y + 5}A1 1 0 1 1 6 {y + 3}Z"/>'
    for y in (2, 14))
EM = 1000
GRID = 24
SPINNER = 0xE10A
SPINNER_FRAMES = 12
FIRST_FRAME = 0xF510


def contours(recording):
    out, current = [], []
    for op, args in recording.value:
        current.append((op, args))
        if op in ("closePath", "endPath"):
            out.append(current)
            current = []
    return out


def points(contour):
    return [p for _, args in contour for p in args if p is not None]


def area(poly):
    return sum(x0 * y1 - x1 * y0 for (x0, y0), (x1, y1) in zip(poly, poly[1:] + poly[:1])) / 2


def inside(pt, poly):
    x, y = pt
    hit = False
    for (x0, y0), (x1, y1) in zip(poly, poly[1:] + poly[:1]):
        if (y0 > y) != (y1 > y) and x < x0 + (y - y0) * (x1 - x0) / (y1 - y0):
            hit = not hit
    return hit


def agent_glyph(svg_text, glyph_set):
    paths = re.findall(r'<path[^>]*\sd="([^"]+)"', svg_text)
    if not paths:
        raise SystemExit("no path in agent icon")
    scale = EM / GRID
    recording = RecordingPen()
    flip = TransformPen(Cu2QuPen(recording, 1.0, reverse_direction=False),
                        (scale, 0, 0, -scale, 0, EM))
    for d in paths:
        parse_path(d, flip)
    shapes = contours(recording)
    polys = [points(c) for c in shapes]
    pen = TTGlyphPen(glyph_set)
    for i, shape in enumerate(shapes):
        depth = sum(1 for j, other in enumerate(polys) if j != i and inside(polys[i][0], other))
        clockwise = area(polys[i]) < 0
        want_clockwise = depth % 2 == 0
        target = pen if clockwise == want_clockwise else ReverseContourPen(pen)
        replay = RecordingPen()
        replay.value = shape
        replay.replay(target)
    return pen.glyph()


def arc_center(glyph_set, name):
    bounds = BoundsPen(glyph_set)
    glyph_set[name].draw(bounds)
    left, bottom, _, top = bounds.bounds
    return left + (top - bottom) / 2, (top + bottom) / 2


def turned(glyph_set, name, degrees):
    a = radians(-degrees)
    cx, cy = arc_center(glyph_set, name)
    pen = TTGlyphPen(glyph_set)
    turn = TransformPen(pen, (cos(a), sin(a), -sin(a), cos(a),
                              cx - cx * cos(a) + cy * sin(a), cy - cx * sin(a) - cy * cos(a)))
    glyph_set[name].draw(turn)
    return pen.glyph()


def main(lucide_path, svg_dir, out_path):
    font = TTFont(lucide_path)
    options = Options()
    options.drop_tables += ["GSUB", "GPOS"]
    subsetter = Subsetter(options)
    subsetter.populate(unicodes=LUCIDE)
    subsetter.subset(font)
    glyf = font["glyf"]
    drawn = {}
    for code, name in AGENTS.items():
        with open(f"{svg_dir}/{name}") as f:
            drawn[code] = agent_glyph(f.read(), font.getGlyphSet())
    drawn[TERMINAL] = agent_glyph(TERMINAL_SVG, font.getGlyphSet())
    drawn[SERVER] = agent_glyph(SERVER_SVG, font.getGlyphSet())
    spinner = font.getBestCmap()[SPINNER]
    for i in range(SPINNER_FRAMES):
        drawn[FIRST_FRAME + i] = turned(font.getGlyphSet(), spinner, i * 360 / SPINNER_FRAMES)
    order = list(font.getGlyphOrder()) + [f"uni{code:04X}" for code in drawn]
    font.setGlyphOrder(order)
    glyf.setGlyphOrder(order)
    for code, glyph in drawn.items():
        glyph_name = f"uni{code:04X}"
        glyf[glyph_name] = glyph
        font["hmtx"][glyph_name] = (EM, 0)
        for table in font["cmap"].tables:
            if table.isUnicode():
                table.cmap[code] = glyph_name
    font.save(out_path)


if __name__ == "__main__":
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    main(*sys.argv[1:])
