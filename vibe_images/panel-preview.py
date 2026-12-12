"""Computed preview of the MenuCard photo panel: flat BRAND_WASH vs BRAND_PANEL.

Not a device render. It reproduces expo-linear-gradient's unit-box projection and
alpha compositing over white, with the bundled dish art contain-fitted the way the
style sheet fits it (panel 175x150, padding 8, image maxWidth 134).
"""
from PIL import Image
import glob, os, math

PANEL_W, PANEL_H, PAD, MAX_W = 175, 150, 8, 134
STOPS = [(0.0, (251, 191, 36, 0.20)), (0.55, (251, 191, 36, 0.12)), (1.0, (251, 191, 36, 0.04))]
START, END = (0.05, 0.0), (0.75, 1.0)
FLAT = (251, 191, 36, 0.12)


def at(t, stops):
    if t <= stops[0][0]:
        return stops[0][1]
    for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
        if t <= t1:
            k = 0 if t1 == t0 else (t - t0) / (t1 - t0)
            return tuple(a + (b - a) * k for a, b in zip(c0, c1))
    return stops[-1][1]


def panel(kind):
    img = Image.new("RGB", (PANEL_W, PANEL_H), "#FFFFFF")
    px = img.load()
    dx, dy = END[0] - START[0], END[1] - START[1]
    norm = dx * dx + dy * dy
    for y in range(PANEL_H):
        for x in range(PANEL_W):
            if kind == "flat":
                r, g, b, a = FLAT
            else:
                t = ((x + 0.5) / PANEL_W - START[0]) * dx + ((y + 0.5) / PANEL_H - START[1]) * dy
                t = max(0.0, min(1.0, t / norm))
                r, g, b, a = at(t, STOPS)
            px[x, y] = tuple(round(c + (255 - c) * (1 - a)) for c in (r, g, b))
    return img


def fit(art):
    box_w, box_h = PANEL_W - 2 * PAD, PANEL_H - 2 * PAD
    scale = min(MAX_W / art.width, box_w / art.width, box_h / art.height)
    return art.resize((max(1, round(art.width * scale)), max(1, round(art.height * scale))), Image.LANCZOS)


names = sorted(glob.glob(os.path.join(os.path.dirname(__file__), "..", "customer", "assets", "images", "menu-images", "*.png")))
cells = []
for name in ["image-8.png", "image-3.png", "image-7.png", "image-2.png"]:
    art = Image.open(os.path.join(names[0].rsplit(os.sep, 1)[0], name)).convert("RGBA")
    layer = fit(art)
    for kind in ("flat", "gradient"):
        p = panel(kind)
        p.paste(layer, ((PANEL_W - layer.width) // 2, (PANEL_H - layer.height) // 2), layer)
        cells.append((name, kind, p))

GAP, COLS = 10, 4
sheet = Image.new("RGB", (COLS * PANEL_W + (COLS + 1) * GAP, 2 * PANEL_H + 3 * GAP), "#E9EAEC")
for i, (_, _, p) in enumerate(cells):
    col, row = i % COLS, i // COLS
    sheet.paste(p, (GAP + col * (PANEL_W + GAP), GAP + row * (PANEL_H + GAP)))
out = os.path.join(os.path.dirname(__file__), "panel-flat-vs-gradient.png")
sheet.save(out)
print("order:", [(n, k) for n, k, _ in cells])
print("wrote", out)
for kind in ("flat", "gradient"):
    p = panel(kind)
    print(kind, "corners TL/TR/BL/BR:", p.getpixel((2, 2)), p.getpixel((PANEL_W - 3, 2)), p.getpixel((2, PANEL_H - 3)), p.getpixel((PANEL_W - 3, PANEL_H - 3)))
