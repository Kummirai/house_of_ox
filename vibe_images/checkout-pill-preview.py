"""Computed preview of the Checkout payment and tip buttons, square-ish radius vs the pill.

Geometry is the StyleSheet's own: scrollContent padding 16, section padding 16, optionRow gap 10,
tipRow gap 8, payOption padding 14 with a 20dp icon, tipBtn paddingVertical 12 with a 14sp label.
Fills are the real token values composited over the money card's #FFF7DE head. Icons are drawn as
circles; Ionicons glyphs are not reproduced.
"""
from PIL import Image, ImageDraw, ImageFont
import os

HERE = os.path.dirname(os.path.abspath(__file__))
DPR = 3
SCREEN = 393
CONTENT = SCREEN - 16 * 2 - 16 * 2  # scrollContent padding + section padding
CARD_HEAD = (0xFF, 0xF7, 0xDE)
REG = "C:/Windows/Fonts/arial.ttf"


def over(fg, alpha, bg):
    return tuple(round(f * alpha + b * (1 - alpha)) for f, b in zip(fg, bg))


MONEY_WASH = over((0xFB, 0xBF, 0x24), 0.20, CARD_HEAD)
BLACK = (0, 0, 0)
WHITE = (255, 255, 255)
GOLD = (0xFB, 0xBF, 0x24)


def pill(d, box, radius, fill, outline=None, width=0):
    # React Native clamps a radius to half the shorter side, so 999 draws a true capsule. PIL does
    # not clamp the same way, hence the explicit min.
    h = (box[3] - box[1]) / DPR
    w = (box[2] - box[0]) / DPR
    d.rounded_rectangle(box, radius=min(radius, h / 2, w / 2) * DPR, fill=fill,
                        outline=outline, width=width * DPR)


def label(d, box, text, color, size=14, centered=True):
    f = ImageFont.truetype(REG, size * DPR)
    bb = d.textbbox((0, 0), text, font=f)
    tw, th = bb[2] - bb[0], bb[3] - bb[1]
    x = box[0] + ((box[2] - box[0] - tw) // 2 if centered else 14 * DPR)
    y = box[1] + (box[3] - box[1] - th) // 2 - bb[1]
    d.text((x, y), text, font=f, fill=color)


def row(d, y, radii, pay_h, tip_h):
    """Payment row then tip row, both at the sheet's real widths."""
    pay_r, tip_r, cta_r = radii
    w = (CONTENT * DPR - 10 * DPR) / 2
    for i, (text, active) in enumerate([("Card", True), ("Cash", False)]):
        x = 16 * DPR + i * (w + 10 * DPR)
        box = [x, y, x + w, y + pay_h * DPR]
        pill(d, box, pay_r, BLACK if active else MONEY_WASH,
             outline=BLACK if active else None, width=2 if active else 0)
        label(d, box, text, WHITE if active else BLACK)

    y += pay_h * DPR + 14 * DPR
    tw = (CONTENT * DPR - 3 * 8 * DPR) / 4
    for i, text in enumerate(["R0", "R10", "R20", "Custom"]):
        x = 16 * DPR + i * (tw + 8 * DPR)
        box = [x, y, x + tw, y + tip_h * DPR]
        active = i == 1
        pill(d, box, tip_r, BLACK if active else MONEY_WASH,
             outline=BLACK if active else None, width=2 if active else 0)
        label(d, box, text, WHITE if active else BLACK)

    y += tip_h * DPR + 16 * DPR
    cta = [16 * DPR, y, SCREEN * DPR - 16 * DPR, y + 54 * DPR]
    pill(d, cta, cta_r, GOLD)
    label(d, cta, "Place Order   |   R245.00", BLACK)
    return y + 54 * DPR


PAY_H, TIP_H = 48, 41
GROUP_H = PAY_H + TIP_H + 54 + 30
rows = [("before  radius 14 / 12 / 32", (14, 12, 32)), ("after  borderRadius 999", (999, 999, 999))]
GAP = 56
sheet = Image.new("RGB", (SCREEN * DPR, (GROUP_H + GAP) * DPR * len(rows) + 12 * DPR), (233, 234, 236))
d = ImageDraw.Draw(sheet)
note = ImageFont.truetype(REG, 12 * DPR)
for i, (name, r) in enumerate(rows):
    top = i * ((GROUP_H + GAP) * DPR) + GAP * DPR
    card = [16 * DPR, top, SCREEN * DPR - 16 * DPR, top + GROUP_H * DPR]
    d.rounded_rectangle(card, radius=20 * DPR, fill=WHITE, outline=(230, 230, 230), width=DPR)
    d.text((16 * DPR, top - 22 * DPR), name, font=note, fill=(110, 116, 125))
    row(d, top + 16 * DPR, r, PAY_H, TIP_H)

out = os.path.join(HERE, "checkout-buttons-pill.png")
sheet.save(out)
print("wrote", out, sheet.size)
