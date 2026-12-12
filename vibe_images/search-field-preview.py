"""Computed preview of the home search field: old translucent white vs the solid wash.

Page colour is PageFill's own #FFFFFF. Field geometry is the StyleSheet's (radius 12, padding
14/10, gap 8, 1dp ring at rest). Glyphs are drawn as circles instead of the Ionicons outlines.
Also prints the measured contrast ratios for each pairing.
"""
from PIL import Image, ImageDraw, ImageFont
import os

HERE = os.path.dirname(os.path.abspath(__file__))
DPR = 3
W = 393 * DPR
H = 96 * DPR
REG = "C:/Windows/Fonts/arial.ttf"
PAGE = (255, 255, 255)


def lum(rgb):
    def ch(c):
        c /= 255
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

    r, g, b = rgb
    return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)


def ratio(a, b):
    la, lb = lum(a), lum(b)
    hi, lo = max(la, lb), min(la, lb)
    return (hi + 0.05) / (lo + 0.05)


def over(fg, alpha, bg):
    return tuple(round(f * alpha + b * (1 - alpha)) for f, b in zip(fg, bg))


def field(canvas, fill, ring, placeholder, glyph, text=None):
    d = ImageDraw.Draw(canvas)
    x, w = 20 * DPR, W - 40 * DPR
    top, h = (H - 44 * DPR) // 2, 44 * DPR
    box = [x, top, x + w, top + h]
    if ring:
        d.rounded_rectangle(box, radius=12 * DPR, fill=fill, outline=ring, width=DPR)
    else:
        d.rounded_rectangle(box, radius=12 * DPR, fill=fill)
    gx = x + 14 * DPR
    cy = top + h // 2
    d.ellipse([gx, cy - 8 * DPR, gx + 18 * DPR, cy + 8 * DPR], outline=glyph, width=DPR)
    d.line([gx + 16 * DPR, cy + 15 * DPR, gx + 23 * DPR, cy + 22 * DPR], fill=glyph, width=int(1.6 * DPR))
    f = ImageFont.truetype(REG, 14 * DPR)
    d.text((gx + 26 * DPR, cy - 10 * DPR), text or "Search the menu...", font=f, fill=placeholder)


OLD_FILL = over((255, 255, 255), 0.75, PAGE)
OLD_RING = over((0, 0, 0), 0.1, PAGE)
NEW = (0xF4, 0xF5, 0xF7)
DEEPER = (0xEC, 0xEE, 0xF1)
G400, G500 = (0x9C, 0xA3, 0xAF), (0x6B, 0x72, 0x80)
BLACK = (0, 0, 0)

rows = [
    ("before  75% white + grey seam + shadow", OLD_FILL, OLD_RING, G400, G400),
    ("after   TONES.ink.wash, no ring", NEW, None, G500, G500),
    ("deeper  #ECEEF1, no ring", DEEPER, None, G500, G500),
    ("typed text on after", NEW, None, G500, BLACK),
]
sheet = Image.new("RGB", (W, H * len(rows) + 8 * DPR * (len(rows) - 1)), (233, 234, 236))
d = ImageDraw.Draw(sheet)
lbl = ImageFont.truetype(REG, 11 * DPR)
for i, (name, fill, ring, ph, glyph) in enumerate(rows):
    y = i * (H + 8 * DPR)
    c = Image.new("RGB", (W, H), PAGE)
    field(c, fill, ring, ph, glyph, text="jollof rice" if name.startswith("typed") else None)
    dd = ImageDraw.Draw(c)
    dd.text((20 * DPR, 6 * DPR), name, font=lbl, fill=(120, 126, 135))
    sheet.paste(c, (0, y))
    print(f"{name}: field/page {ratio(fill, PAGE):.2f}:1  placeholder {ratio(ph, fill):.2f}:1  glyph {ratio(glyph, fill):.2f}:1")

out = os.path.join(HERE, "search-field-before-after.png")
sheet.save(out)
print("wrote", out)
