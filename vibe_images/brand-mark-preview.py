"""Computed preview: House of Ox app art in the auth lockup and the home header.

Not a device render (Expo apps here cannot run in web mode). It uses the real assets, the real
auth-bg.jpg backdrop cropped the way resizeMode cover crops it on a 393x852 phone, and the real
dp insets each screen applies, at 3x density.
"""
from PIL import Image, ImageDraw, ImageFont
import os

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
CUST = os.path.join(ROOT, "customer")
DPR = 3
W = 393 * DPR  # 1179

MARK = Image.open(os.path.join(CUST, "assets", "images", "splash-icon.png")).convert("RGBA")
TILE = Image.open(os.path.join(CUST, "assets", "images", "icon.png")).convert("RGBA")
BG = Image.open(os.path.join(CUST, "assets", "images", "auth-bg.jpg")).convert("RGB")
FONT = "C:/Windows/Fonts/arial.ttf"
FONT_B = "C:/Windows/Fonts/arialbd.ttf"


def rounded(img, radius_px):
    """Round the corners of the full-bleed launcher square the way borderRadius does."""
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, img.width - 1, img.height - 1], radius_px * 2, fill=255)
    out = img.copy()
    out.putalpha(mask)
    return out


def mark_at(size_dp, field=False):
    px = size_dp * DPR
    src = TILE if field else MARK
    im = src.resize((px, px), Image.LANCZOS)
    return rounded(im, round(px * 0.31)) if field else im


def text_row(canvas, x, y, string, dp, fill, bold=True, shadow=None):
    d = ImageDraw.Draw(canvas)
    f = ImageFont.truetype(FONT_B if bold else FONT, dp * DPR)
    if shadow:
        d.text((x + DPR, y + DPR), string, font=f, fill=shadow)
    d.text((x, y), string, font=f, fill=fill)
    return d.textbbox((x, y), string, font=f)


def auth_strip():
    # cover-fit 1600x2400 into 393x852dp: scale by height, centre the horizontal crop.
    h = 852 * DPR
    w = round(BG.width * h / BG.height)
    photo = BG.resize((w, h), Image.LANCZOS).crop(((w - W) // 2, 0, (w - W) // 2 + W, h))
    band = photo.crop((0, 0, W, 210 * DPR)).convert("RGBA")
    x, y = 28 * DPR, 68 * DPR
    m = mark_at(46)
    band.alpha_composite(m, (x, y))
    bbox = text_row(band, x + m.width + 10 * DPR, y + 12 * DPR, "House of Ox", 17, (255, 255, 255, 255), shadow=(0, 0, 0, 140))
    # second lockup lower down: the register screen's brand row under the back button
    band2 = photo.crop((0, 120 * DPR, W, 330 * DPR)).convert("RGBA")
    y2 = 26 * DPR
    band2.alpha_composite(m, (x, y2))
    text_row(band2, x + m.width + 10 * DPR, y2 + 12 * DPR, "House of Ox", 17, (255, 255, 255, 255), shadow=(0, 0, 0, 140))
    return band, band2, bbox


def home_strip():
    band = Image.new("RGBA", (W, 96 * DPR), (255, 255, 255, 255))
    x, y = 20 * DPR, (96 * DPR - 32 * DPR) // 2
    m = mark_at(32, field=True)
    band.alpha_composite(m, (x, y))
    text_row(band, x + m.width + 9 * DPR, y + 3 * DPR, "House of Ox", 20, (0, 0, 0, 255))
    # the bare mark on white, to show why the field variant is needed
    bare = Image.new("RGBA", (W // 2, 96 * DPR), (255, 255, 255, 255))
    bm = mark_at(32)
    bare.alpha_composite(bm, (20 * DPR, (96 * DPR - bm.height) // 2))
    text_row(bare, 20 * DPR + bm.width + 9 * DPR, 30 * DPR, "no field", 13, (120, 120, 120, 255), bold=False)
    return band, bare


auth, reg, _ = auth_strip()
home, bare = home_strip()
gap = 12 * DPR
sheet = Image.new("RGB", (W, auth.height + reg.height + home.height + bare.height + 4 * gap), (233, 234, 236))
y = gap
for im in (auth, reg, home, bare):
    sheet.paste(im.convert("RGB"), (0, y))
    y += im.height + gap
out = os.path.join(HERE, "brand-mark-auth-home.png")
sheet.save(out)
print("rows top->bottom: login lockup, register lockup, home header (tiled), home header (bare mark)")
print("wrote", out)
