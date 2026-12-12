import json, math
from PIL import Image, ImageDraw, ImageFont

DPR = 3
PAGE_W = 430
GM = json.load(open("node_modules/@expo/vector-icons/build/vendor/react-native-vector-icons/glyphmaps/Ionicons.json"))
FONT = "node_modules/@expo/vector-icons/build/vendor/react-native-vector-icons/Fonts/Ionicons.ttf"
BOLD = "C:/Windows/Fonts/arialbd.ttf"
REG = "C:/Windows/Fonts/arial.ttf"

GOLD = (251, 191, 36)
WASH = tuple(round(255 - 0.08 * (255 - c)) for c in GOLD)  # BRAND_WASH at 8% on white
INK = (0, 0, 0)
GRAY = (107, 114, 128)

CATS = [("Pizza", "pizza"), ("Burgers", "fast-food"), ("Sushi", "fish"),
        ("Drinks", "cafe"), ("Desserts", "ice-cream")]
CATS = [(n, k) for n, k in CATS if k in GM] or [(n, "restaurant") for n, _ in CATS]


def glyph(name, size, color):
    return ImageFont.truetype(FONT, int(size * DPR), index=0).getbbox(chr(GM[name]))[2], chr(GM[name]), color


def text(s, size, color, bold=True):
    return ImageFont.truetype(BOLD if bold else REG, int(size * DPR)), s, color


def pill(d, x, y, w, h, fill, r=20):
    d.rounded_rectangle([x * DPR, y * DPR, (x + w) * DPR, (y + h) * DPR],
                        radius=r * DPR, fill=fill)


def measure(draw, s, font):
    b = draw.textbbox((0, 0), s, font=font)
    return b[2] - b[0], b[3] - b[1], b[1]


def row_before(page, d, y):
    x = 20
    for i, (name, icon) in enumerate(CATS):
        active = i == 0
        f_txt, s, col = text(name, 12, INK if active else GRAY, bold=False)
        tw, th, ty = measure(d, s, f_txt)
        w = max(70, 50 + 24, tw / DPR + 24)
        # icon tile
        pill(d, x + (w - 50) / 2, y, 50, 50, GOLD if active else WASH, r=25)
        gi = ImageFont.truetype(FONT, int(24 * DPR))
        gb = d.textbbox((0, 0), chr(GM[icon]), font=gi)
        d.text(((x + w / 2) * DPR - (gb[0] + gb[2]) / 2,
                (y + 25) * DPR - (gb[1] + gb[3]) / 2), chr(GM[icon]), font=gi, fill=INK)
        d.text(((x + w / 2) * DPR - tw / 2, (y + 56) * DPR - ty), s, font=f_txt, fill=col)
        x += w + 12
    return y + 78


def row_after(page, d, y):
    x = 20
    for i, (name, icon) in enumerate(CATS):
        active = i == 0
        f_txt, s, col = text(name, 13, GOLD if active else INK)
        f_ic = ImageFont.truetype(FONT, 16 * DPR)
        tw, th, ty = measure(d, s, f_txt)
        ib = d.textbbox((0, 0), chr(GM[icon]), font=f_ic)
        iw, ih = (ib[2] - ib[0]) / DPR, (ib[3] - ib[1]) / DPR
        w = 14 + max(iw, 16) + 6 + tw / DPR + 14
        h = 34
        pill(d, x, y, w, h, INK if active else WASH)
        icol = GOLD if active else INK
        cy = (y + h / 2) * DPR
        d.text(((x + 14) * DPR - ib[0], cy - (ib[1] + ib[3]) / 2), chr(GM[icon]), font=f_ic, fill=icol)
        d.text((x * DPR + (14 + max(iw, 16) + 6) * DPR, cy - (ty + th / 2)), s, font=f_txt, fill=col)
        x += w + 12
    return y + 34


H = 150
sheet = Image.new("RGB", (PAGE_W * DPR + 20 * DPR, H * 2 * DPR + 78 * DPR), (238, 239, 241))
d = ImageDraw.Draw(sheet)
lab = ImageFont.truetype(BOLD, 15)
sm = ImageFont.truetype(REG, 13)
title = ImageFont.truetype(BOLD, 17 * DPR)

for idx, (caption, renderer) in enumerate([("before — tile behind the glyph", row_before),
                                           ("after — same chip as the menu screen", row_after)]):
    top = (12 + idx * (H + 22)) * DPR
    d.text((20 * DPR, top - 24 * DPR), "", font=lab)
    page = Image.new("RGB", (PAGE_W * DPR, H * DPR), (255, 255, 255))
    pd = ImageDraw.Draw(page)
    pd.text((20 * DPR, 14 * DPR), "Categories", font=title, fill=INK)
    fa = ImageFont.truetype(BOLD, 13 * DPR)
    ab = pd.textbbox((0, 0), "All", font=fa)
    pd.text(((PAGE_W - 20) * DPR - (ab[2] - ab[0]), 18 * DPR - ab[1]), "All", font=fa, fill=GRAY)
    end_y = renderer(page, pd, 46)
    sheet.paste(page, (10 * DPR, top))
    d.rectangle([10 * DPR, top, 10 * DPR + page.width - 1, top + page.height - 1],
                outline=(205, 206, 210))
    d.text((10 * DPR, top + page.height + 6), caption, font=lab, fill=(30, 32, 36))

out = "../vibe_images/category-chip-parity.png"
sheet.save(out)
print("wrote", out, sheet.size, "rows:", CATS)
