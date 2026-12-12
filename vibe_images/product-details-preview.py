"""Computed preview of the product details modal, before and after the safe-area and hero fixes.

Geometry is the component's own: hero 350 + insets.top, sheet radius 24 pulled up 24, header padding
20 with a 22/700 title and price, 22dp category tile, sticky bar paddingTop 12 with 40dp quantity
circles and a gold pill CTA of paddingVertical 14. insets.top = 24 and insets.bottom = 48 (Android
three-button nav), drawn as the device's own bar so the collision is visible. Dish art, the close
glyph and the star are simple shapes, not the real assets.
"""
from PIL import Image, ImageDraw, ImageFont
import os

HERE = os.path.dirname(os.path.abspath(__file__))
DPR = 2
W_DP, H_DP = 393, 852
IN_TOP, IN_BOT = 24, 48
W, H = W_DP * DPR, H_DP * DPR
NAV_TOP = H - IN_BOT * DPR
REG = "C:/Windows/Fonts/arial.ttf"
BOLD = "C:/Windows/Fonts/arialbd.ttf"
WHITE = (255, 255, 255)
BLACK = (0, 0, 0)
GOLD = (251, 191, 36)
G500 = (107, 114, 128)
# rgba(0,0,0,0.7) over the pale gold panel, flattened because the sheet is RGB.
SCRIM = (76, 74, 66)


def panel(px, py, w, h):
    """BRAND_PANEL over white: 20% gold at the start of the diagonal, 12% at 55%, 4% at the end."""
    t = ((px / w) * 0.70 + (py / h) * 1.0) / 1.70 - 0.05 / 1.70
    t = max(0.0, min(1.0, t))
    a = 0.20 + (0.12 - 0.20) * (t / 0.55) if t <= 0.55 else 0.12 + (0.04 - 0.12) * ((t - 0.55) / 0.45)
    return tuple(round(255 * (1 - a) + c * a) for c in (0xFB, 0xBF, 0x24))


def rrect(d, box, r, fill=None, outline=None, width=0):
    d.rounded_rectangle([b * DPR for b in box], radius=r * DPR, fill=fill, outline=outline, width=width * DPR)


def text(d, xy, s, size, fill, bold=False):
    f = ImageFont.truetype(BOLD if bold else REG, int(size * DPR))
    d.text((xy[0] * DPR, xy[1] * DPR), s, font=f, fill=fill)


def screen(fixed):
    img = Image.new("RGB", (W, H), WHITE)
    d = ImageDraw.Draw(img)
    hero_h = 350 + IN_TOP
    for y in range(0, int(hero_h * DPR), 2):
        for x in range(0, W, 6):
            d.point((x, y), fill=panel(x, y, W, hero_h * DPR))
    # dish art
    cx, cy = W / 2, (hero_h / 2 + IN_TOP / 2) * DPR
    r = 130 * DPR
    d.ellipse([cx - r, cy - r * 0.8, cx + r, cy + r * 0.8], fill=(196, 122, 62))
    d.ellipse([cx - r * 0.8, cy - r * 0.6, cx + r * 0.8, cy + r * 0.6], fill=(222, 148, 84))

    if fixed:
        ccx = W_DP - 34
        rrect(d, [W_DP - 52, IN_TOP + 12, W_DP - 16, IN_TOP + 48], 18, fill=SCRIM)
        d.line([(ccx - 5) * DPR, (IN_TOP + 24) * DPR, (ccx + 5) * DPR, (IN_TOP + 36) * DPR], fill=WHITE, width=DPR)
        d.line([(ccx + 5) * DPR, (IN_TOP + 24) * DPR, (ccx - 5) * DPR, (IN_TOP + 36) * DPR], fill=WHITE, width=DPR)
        rrect(d, [16, IN_TOP + 20, 66, IN_TOP + 41], 12, fill=SCRIM)
        text(d, (24, IN_TOP + 22), "*", 12, GOLD, True)
        text(d, (36, IN_TOP + 23), "4.7", 11, WHITE, True)

    # sheet
    top = hero_h - 24
    rrect(d, [0, top, W_DP, H_DP], 24, fill=tuple(round(255 * (1 - 0.06) + c * 0.06) for c in (0xFB, 0xBF, 0x24)))
    text(d, (20, top + 20), "Smash Beef Burger", 22, BLACK, True)
    text(d, (W_DP - 100, top + 20), "R89.00", 22, BLACK, True)
    rrect(d, [20, top + 56, 42, top + 78], 11, fill=panel(20, 20, W, hero_h * DPR))
    text(d, (26, top + 59), "*", 11, BLACK)
    text(d, (48, top + 60), "Burgers", 14, G500)
    text(d, (20, top + 104), "About this item", 14, BLACK, True)
    text(d, (20, top + 128), "Two seared patties, cheddar, pickles and the house", 14, G500)
    text(d, (20, top + 150), "sauce in a toasted brioche bun.", 14, G500)

    # sticky bar
    bar_h = 12 + 46 + (32 if not fixed else IN_BOT + 16)
    by = H_DP - bar_h
    d.rectangle([0, by * DPR, W, H], fill=WHITE)
    d.line([0, by * DPR, W, by * DPR], fill=tuple(round(255 * (1 - 0.35) + c * 0.35) for c in (0xFB, 0xBF, 0x24)), width=DPR)
    qy = by + 12
    rrect(d, [20, qy, 60, qy + 40], 20, fill=BLACK)
    text(d, (36, qy + 8), "-", 18, WHITE, True)
    text(d, (72, qy + 8), "2", 20, BLACK, True)
    rrect(d, [100, qy, 140, qy + 40], 20, fill=BLACK)
    text(d, (115, qy + 8), "+", 18, WHITE, True)
    rrect(d, [156, qy, W_DP - 20, qy + 46], 32, fill=GOLD)
    text(d, (200, qy + 13), "Order Now", 15, BLACK, True)
    text(d, (290, qy + 13), "R178.00", 15, BLACK, True)

    # the device's own navigation bar, painted last because it is above the app
    nav = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    nd = ImageDraw.Draw(nav)
    nd.rectangle([0, NAV_TOP, W, H], fill=(12, 12, 12, 235))
    for i, cxp in enumerate([W_DP * 0.28, W_DP * 0.5, W_DP * 0.72]):
        cyy = (H_DP - IN_BOT / 2) * DPR
        if i == 0:
            nd.polygon([(cxp * DPR - 9 * DPR, cyy), (cxp * DPR + 5 * DPR, cyy - 9 * DPR), (cxp * DPR + 5 * DPR, cyy + 9 * DPR)], fill=(235, 235, 235, 255))
        elif i == 1:
            nd.ellipse([cxp * DPR - 10 * DPR, cyy - 10 * DPR, cxp * DPR + 10 * DPR, cyy + 10 * DPR], outline=(235, 235, 235, 255), width=DPR)
        else:
            nd.rectangle([cxp * DPR - 9 * DPR, cyy - 9 * DPR, cxp * DPR + 9 * DPR, cyy + 9 * DPR], outline=(235, 235, 235, 255), width=DPR)
    img = Image.alpha_composite(img.convert("RGBA"), nav).convert("RGB")
    d = ImageDraw.Draw(img)
    label = "after  insets.bottom + 16" if fixed else "before  paddingBottom: 32"
    text(d, (10, 4), label, 12, (60, 64, 72) if fixed else (120, 40, 40), True)
    return img, bar_h


a, before_h = screen(False)
b, after_h = screen(True)
sheet = Image.new("RGB", (a.width * 2 + 16 * DPR, a.height), (226, 228, 232))
sheet.paste(a, (0, 0))
sheet.paste(b, (a.width + 16 * DPR, 0))
out = os.path.join(HERE, "product-details-fixes.png")
sheet.save(out)
print(f"sticky bar before {before_h}dp, after {after_h}dp; nav bar {IN_BOT}dp; out {out}")
