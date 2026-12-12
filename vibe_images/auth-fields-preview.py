"""Computed preview: auth input pill with the 1.5dp silver ring vs no ring.

Real auth-bg.jpg cropped the way resizeMode cover crops it on a 393x852dp phone, real StyleSheet
values (height 56, radius 28, padding 16, gap 12), 3x density.
"""
from PIL import Image, ImageDraw, ImageFont
import os

HERE = os.path.dirname(os.path.abspath(__file__))
CUST = os.path.join(os.path.dirname(HERE), "customer")
DPR = 3
W = 393 * DPR
BG = Image.open(os.path.join(CUST, "assets", "images", "auth-bg.jpg")).convert("RGB")
REG = "C:/Windows/Fonts/arial.ttf"
SILVER = (199, 204, 209)
GOLD_INK = (234, 88, 12)  # only to place the glyph; the real glyph colour comes from TONES.people
PEOPLE = (15, 118, 110)


def field(canvas, x, y, w, ring, placeholder):
    h = 56 * DPR
    d = ImageDraw.Draw(canvas)
    if ring:
        d.rounded_rectangle([x, y, x + w, y + h], radius=28 * DPR, fill=(255, 255, 255, 255),
                            outline=SILVER, width=int(round(1.5 * DPR)))
    else:
        d.rounded_rectangle([x, y, x + w, y + h], radius=28 * DPR, fill=(255, 255, 255, 255))
    # the mail glyph slot, then the placeholder text 12dp after it
    gx = x + 16 * DPR
    d.ellipse([gx + 2 * DPR, y + h // 2 - 10 * DPR, gx + 20 * DPR, y + h // 2 + 8 * DPR], outline=PEOPLE, width=DPR)
    f = ImageFont.truetype(REG, 16 * DPR)
    d.text((gx + 32 * DPR, y + h // 2 - 10 * DPR), placeholder, font=f, fill=(138, 144, 153, 255))


def band(top_dp):
    h = 852 * DPR
    w = round(BG.width * h / BG.height)
    photo = BG.resize((w, h), Image.LANCZOS).crop(((w - W) // 2, 0, (w - W) // 2 + W, h))
    return photo.crop((0, top_dp * DPR, W, (top_dp + 200) * DPR)).convert("RGBA")


for name, top in (("ring", 560), ("clean", 560)):
    b = band(top)
    d = ImageDraw.Draw(b)
    d.rectangle([0, 0, W, 12 * DPR], fill=(9, 10, 11, 255))
    x, w = 28 * DPR, W - 56 * DPR
    if name == "ring":
        field(b, x, 40 * DPR, w, True, "Email address")
        field(b, x, 116 * DPR, w, True, "Password")
    else:
        field(b, x, 40 * DPR, w, False, "Email address")
        field(b, x, 116 * DPR, w, False, "Password")
    b.convert("RGB").save(os.path.join(HERE, f"auth-fields-{name}.png"))
    print("wrote", f"auth-fields-{name}.png")
