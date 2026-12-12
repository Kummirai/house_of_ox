"""Before/after of the brand gold sitting behind dish art and the category icon tiles.

Both read from src/theme/accents.ts: BRAND_PANEL is the diagonal Fill (start 0.05,0 -> end 0.75,1,
stops at 0 / 0.55 / 1) painted by CardFill inside MenuCard's imageWrap (150dp tall, 8dp padding,
card radius 16), and BRAND_WASH is the flat disc behind CategoryCard's 50dp icon circle.

Before: panel 0.20 / 0.12 / 0.04, wash 0.12. After: panel 0.14 / 0.08 / 0.02, wash 0.08.
The gradient is rasterised at 64px and upscaled; it is smooth, so that loses nothing. The plate and
the fork glyph are stand-ins for the bundled dish art and Ionicons.
"""
import os

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
DPR = 3
WHITE = (255, 255, 255)
BLACK = (0, 0, 0)
GOLD = (251, 191, 36)
GRAY500 = (0x6B, 0x72, 0x80)
GRAY600 = (0x4B, 0x55, 0x63)
CARD_W = 174
PANEL_H = 150
REG = "C:/Windows/Fonts/arial.ttf"
BOLD = "C:/Windows/Fonts/arialbd.ttf"

BEFORE = {"panel": [(0.0, 0.20), (0.55, 0.12), (1.0, 0.04)], "wash": 0.12}
AFTER = {"panel": [(0.0, 0.14), (0.55, 0.08), (1.0, 0.02)], "wash": 0.08}


def px(v):
    return round(v * DPR)


def over(a, bg=WHITE):
    return tuple(round(g * a + b * (1 - a)) for g, b in zip(GOLD, bg))


def ramp(stops, t):
    pts = [(loc, over(a)) for loc, a in stops]
    for (l0, c0), (l1, c1) in zip(pts, pts[1:]):
        if t <= l1:
            k = 0 if l1 == l0 else (t - l0) / (l1 - l0)
            return tuple(round(c0[i] + (c1[i] - c0[i]) * k) for i in range(3))
    return pts[-1][1]


def panel_fill(stops, w, h):
    """The Fill's own diagonal: start (0.05, 0) -> end (0.75, 1) in unit space."""
    small = 64
    sx, sy, ex, ey = 0.05, 0.0, 0.75, 1.0
    dx, dy = ex - sx, ey - sy
    norm = dx * dx + dy * dy
    img = Image.new("RGB", (small, small))
    dots = img.load()
    for j in range(small):
        for i in range(small):
            u, v = i / (small - 1) - sx, j / (small - 1) - sy
            t = max(0.0, min(1.0, (u * dx + v * dy) / norm))
            dots[i, j] = ramp(stops, t)
    return img.resize((w, h), Image.BILINEAR)


def rounded(mask_box, radius, size):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle(mask_box, radius=radius, fill=255)
    return m


def dish(d, cx, cy, r):
    """A plate: rim, well, and a mound of food, so the panel shows around it."""
    d.ellipse([cx - r, cy - r * 0.86, cx + r, cy + r * 0.86], fill=(246, 246, 248),
              outline=(226, 227, 231), width=DPR)
    d.ellipse([cx - r * 0.74, cy - r * 0.62, cx + r * 0.74, cy + r * 0.62],
              fill=(252, 252, 253), outline=(232, 233, 237), width=DPR)
    d.ellipse([cx - r * 0.44, cy - r * 0.30, cx + r * 0.44, cy + r * 0.36],
              fill=(176, 108, 58))
    d.ellipse([cx - r * 0.30, cy - r * 0.34, cx + r * 0.22, cy - r * 0.02],
              fill=(205, 133, 74))


def card(stops, wash, top):
    """One product card plus one category chip, both painted with the given fills."""
    x0 = px(16)
    box = [x0, top, x0 + px(CARD_W), top + px(PANEL_H + 62)]
    sheet.paste(Image.new("RGB", (box[2] - box[0], box[3] - box[1]), WHITE), box[:2],
                rounded([0, 0, box[2] - box[0] - 1, box[3] - box[1] - 1], px(16),
                         (box[2] - box[0], box[3] - box[1])))

    pw, ph = px(CARD_W - 16), px(PANEL_H)
    panel = panel_fill(stops, pw, ph)
    # The card clips its children, so the panel takes the card's top corners and stays square below.
    mask = rounded([0, -px(20), pw - 1, ph - 1], px(16), (pw, ph))
    sheet.paste(panel, (x0 + px(8), top + px(8)), mask)

    d = ImageDraw.Draw(sheet)
    # The card's own lift is a shadow (0.06 / 2 / 8); a hairline stands in for its edge so the
    # white card stays visible on the white page. The chip gets no such stroke, which is the point.
    d.rounded_rectangle(box, radius=px(16), outline=(235, 236, 238), width=DPR)
    cx, cy = x0 + px(CARD_W / 2), top + px(8 + PANEL_H / 2)
    dish(d, cx, cy, px(52))

    d.text((x0 + px(12), top + px(PANEL_H + 18)), "Rustic Chicken Curry",
           font=ImageFont.truetype(BOLD, 14 * DPR), fill=BLACK)
    d.text((x0 + px(12), top + px(PANEL_H + 38)), "R148.00",
           font=ImageFont.truetype(BOLD, 14 * DPR), fill=BLACK)

    # Category chip: the 50dp disc, the wash under it, and the label beneath.
    chx = box[2] + px(26)
    chy = top + px(12)
    d.ellipse([chx, chy, chx + px(50), chy + px(50)], fill=over(wash))
    g = px(25)
    d.line([(chx + g - px(7), chy + px(14)), (chx + g - px(7), chy + px(36))],
           fill=BLACK, width=px(2))
    d.line([(chx + g + px(7), chy + px(14)), (chx + g + px(7), chy + px(36))],
           fill=BLACK, width=px(2))
    d.line([(chx + g - px(11), chy + px(18)), (chx + g - px(3), chy + px(18))],
           fill=BLACK, width=px(2))
    d.text((chx - px(14), chy + px(58)), "Curries",
           font=ImageFont.truetype(REG, 12 * DPR), fill=GRAY600)
    return box[3]


ROWS = [("before  panel 0.20 / 0.12 / 0.04   wash 0.12", BEFORE),
        ("after  panel 0.14 / 0.08 / 0.02   wash 0.08", AFTER)]
GAP = 40
ROW_H = PANEL_H + 62
# PageFill is flat white, and the category rail sits directly on it, so the chip is judged against
# #FFFFFF rather than a grey field.
sheet = Image.new("RGB", (px(CARD_W + 16 * 2 + 130),
                          px(ROW_H * 2 + GAP + 46)), WHITE)
d = ImageDraw.Draw(sheet)
note = ImageFont.truetype(REG, 12 * DPR)
y = px(34)
for name, fills in ROWS:
    d.text((px(16), y - px(26)), name, font=note, fill=(110, 116, 125))
    bottom = card(fills["panel"], fills["wash"], y)
    y = bottom + px(GAP)

out = os.path.join(HERE, "brand-wash-subtle.png")
sheet.save(out)
print("wrote", out, sheet.size)
