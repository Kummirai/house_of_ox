"""Before/after of the Order Delivered note in src/app/tracking.tsx.

Geometry is the StyleSheet's own: modalCard width 80% of a 393dp screen, padding 32, radius 24;
modalIconWrap marginBottom 16; title 22/700, order 16/700, sub 14/400, prompt 16/700, stars 30dp
with gap 10, ratingInput minHeight 64 with padding 12 and radius 14, modalBtn paddingVertical 14 /
paddingHorizontal 40 / marginTop 16, modalSkip marginTop 14.

Card tone="kitchen" is inert (Card only paints a sheen when a fill is named), so the note is the
white card it really is, floating on the rgba(0,0,0,0.5) overlay. Line boxes use Arial's own
metrics rather than RN's platform line heights. Ionicons and the star shapes are drawn as
approximations of the glyphs.
"""
import math
import os

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
DPR = 3
SCREEN = 393
CARD_W = round(SCREEN * 0.80)
PAD = 32
COL = CARD_W - PAD * 2
OVERLAY_BG = (94, 96, 101)  # rgba(0,0,0,0.5) over the white map screen
WHITE = (255, 255, 255)
BLACK = (0, 0, 0)
GOLD = (0xFB, 0xBF, 0x24)
SILVER = (0xC7, 0xCC, 0xD1)
GRAY500 = (0x6B, 0x72, 0x80)
DANGER = (0xCF, 0x13, 0x22)
KITCHEN = (0x3A, 0x77, 0x17)
INPUT_BG = (0xF2, 0xF2, 0xF2)  # rgba(0,0,0,0.05) over white
NOTE = "#0142"
SUB_TEXT = "Thank you for ordering with House of Ox"
BODY = "Food was hot and the rider was friendly."
LABEL = "Rate Delivery"
REG = "C:/Windows/Fonts/arial.ttf"
BOLD = "C:/Windows/Fonts/arialbd.ttf"


def px(v):
    return round(v * DPR)


def capsule(d, box, radius, fill):
    # React Native clamps a radius to half the shorter side, so 999 draws a true capsule.
    # PIL does not clamp the same way, hence the explicit min.
    h = (box[3] - box[1]) / DPR
    w = (box[2] - box[0]) / DPR
    d.rounded_rectangle(box, radius=min(radius, h / 2, w / 2) * DPR, fill=fill)


def font(size, bold):
    return ImageFont.truetype(BOLD if bold else REG, size * DPR)


def text_w(s, f):
    bb = f.getbbox(s)
    return bb[2] - bb[0]


def line_height(f, s):
    bb = f.getbbox(s)
    return round((bb[3] - bb[1]) * 1.18)


def wrap(s, f, max_w):
    out, cur = [], ""
    for w in s.split(" "):
        trial = (cur + " " + w).strip()
        if cur and text_w(trial, f) > max_w:
            out.append(cur)
            cur = w
        else:
            cur = trial
    if cur:
        out.append(cur)
    return out


def text(d, x, y, s, size, color, bold=False):
    f = font(size, bold)
    bb = f.getbbox(s)
    d.text((x - bb[0], y - bb[1]), s, font=f, fill=color)
    return line_height(f, s)


def tblock(d, y, s, size, color, bold, centered, col0, col_w):
    """A Text child: stretched to the column, so textAlign only moves the glyphs inside it."""
    return text(d, col0 + ((col_w - text_w(s, font(size, bold))) / 2 if centered else 0),
                y, s, size, color, bold)


def star(d, cx, cy, r, color, filled):
    pts = []
    for i in range(10):
        ang = -math.pi / 2 + i * math.pi / 5
        rad = r if i % 2 == 0 else r * 0.45
        pts.append((cx + rad * math.cos(ang), cy + rad * math.sin(ang)))
    if filled:
        d.polygon(pts, fill=color)
    else:
        d.line(pts + [pts[0]], fill=color, width=max(1, round(1.4 * DPR)), joint="curve")


def check_circle(d, cx, cy, r):
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=KITCHEN)
    d.line([(cx - r * 0.42, cy + r * 0.02), (cx - r * 0.12, cy + r * 0.34),
            (cx + r * 0.46, cy - r * 0.30)], fill=WHITE,
           width=max(2, round(r * 0.16)), joint="curve")


def note(d, x0, y0, centered, btn_radius, paint_card=True):
    """Lays out the delivered note from the card's top-left. Returns the card's bottom edge."""
    col0 = x0 + px(PAD)
    f14 = font(14, False)

    def place(w_dp):
        """Left edge for a w_dp-wide block: column start, or centered in the column."""
        if centered:
            return col0 + (px(COL) - px(w_dp)) / 2
        return col0

    if paint_card:
        probe_h = NOTE_HEIGHT
        capsule(d, [x0, y0, x0 + px(CARD_W), y0 + px(probe_h)], 24, WHITE)

    y = y0 + px(PAD)
    r = px(32)
    check_circle(d, place(64) + r, y + r, r)
    y += px(64 + 16)

    y += tblock(d, y, "Order Delivered!", 22, BLACK, True, centered, col0, px(COL)) + px(8)
    y += tblock(d, y, NOTE, 16, DANGER, True, centered, col0, px(COL)) + px(8)
    for row in wrap(SUB_TEXT, f14, px(COL)):
        y += tblock(d, y, row, 14, GRAY500, False, centered, col0, px(COL))
    y += px(8)

    y += tblock(d, y, "How was the delivery?", 16, BLACK, True, centered,
                col0, px(COL)) + px(16)
    cy = y + px(12) + px(15)
    for i in range(5):
        filled = i < 4
        star(d, place(5 * 30 + 4 * 10) + px(i * 40 + 15), cy, px(13),
             GOLD if filled else SILVER, filled)
    y += px(12 + 30 + 14)

    input_h = max(64, 24 + 2 * (line_height(f14, BODY) / DPR))
    capsule(d, [col0, y, col0 + px(COL), y + px(input_h)], 14, INPUT_BG)
    ty = y + px(12)
    for row in wrap(BODY, f14, px(COL) - px(24)):
        ty += text(d, col0 + px(12), ty, row, 14, BLACK)
    y += px(input_h) + px(16)

    lf = font(16, True)
    lw_dp = text_w(LABEL, lf) / DPR
    btn_w = (lw_dp + 80) if centered else COL
    left = place(btn_w)
    box = [left, y, left + px(btn_w), y + px(28) + line_height(lf, LABEL)]
    capsule(d, box, btn_radius, BLACK)
    tx = box[0] + px(40) if not centered else box[0] + (box[2] - box[0] - lw_dp * DPR) / 2
    text(d, tx, box[1] + px(14), LABEL, 16, WHITE, True)
    y = box[3] + px(14)

    # modalSkip already carries textAlign center, so it reads centered in both variants.
    y += tblock(d, y, "Not now", 14, GRAY500, False, True, col0, px(COL))
    return y + px(PAD)


probe = ImageDraw.Draw(Image.new("RGB", (10, 10)))
NOTE_HEIGHT = note(probe, 0, 0, False, 16, paint_card=False) / DPR

VARIANTS = [
    ("before  content container stretches, modalBtn radius 16", False, 16),
    ("after  alignItems center + textAlign center, radius 999", True, 999),
]

GAP = 44
TOP = 34
total = TOP * 2 + NOTE_HEIGHT * len(VARIANTS) + GAP * (len(VARIANTS) - 1)
sheet = Image.new("RGB", (SCREEN * DPR, px(total)), OVERLAY_BG)
d = ImageDraw.Draw(sheet)
label_font = font(11, False)
y = 0
for name, centered, radius in VARIANTS:
    d.text((px(16), y + px(8)), name, font=label_font, fill=(230, 233, 238))
    bottom = note(d, (SCREEN * DPR - CARD_W * DPR) // 2, y + px(TOP), centered, radius)
    y = bottom + px(GAP)

out = os.path.join(HERE, "delivered-modal-centered.png")
sheet.save(out)
print("wrote", out, sheet.size, "card height dp", round(NOTE_HEIGHT))
