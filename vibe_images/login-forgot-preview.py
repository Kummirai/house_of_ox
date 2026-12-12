"""Computed preview of the sign-in form with the new Forgot password action.

Real auth-bg.jpg cropped the way resizeMode cover crops it on a 393x852dp phone; every dp value and
colour below is read from src/app/auth/login.tsx (field 56/radius 28/padding 16/gap 14, link 13/600
gold, button 56/radius 28 gold with black 700 label). Arial stands in for the platform font, and the
mail and lock glyphs are drawn as circles rather than the real Ionicons outlines.
"""
from PIL import Image, ImageDraw, ImageFont
import os

HERE = os.path.dirname(os.path.abspath(__file__))
CUST = os.path.join(os.path.dirname(HERE), "customer")
DPR = 3
W = 393 * DPR
BG = Image.open(os.path.join(CUST, "assets", "images", "auth-bg.jpg")).convert("RGB")
REG = "C:/Windows/Fonts/arial.ttf"
BOLD = "C:/Windows/Fonts/arialbd.ttf"
GOLD = (251, 191, 36)
PEOPLE = (15, 118, 110)
MONEY = (202, 138, 4)
DIM = (138, 144, 153)

h = 852 * DPR
w = round(BG.width * h / BG.height)
photo = BG.resize((w, h), Image.LANCZOS).crop(((w - W) // 2, 0, (w - W) // 2 + W, h))

# AuthBackdrop's own fade: black rising from 0 at 66% of the screen height to 0.8 at 78% of the
# fade band and 1.0 at the bottom. Without it the preview shows the link over raw photo.
fade = Image.new("L", (1, h), 0)
top = round(0.66 * h)
for yy in range(h):
    if yy < top:
        fade.putpixel((0, yy), 0)
    else:
        p = (yy - top) / (h - top)
        a = 0.8 * (p / 0.78) if p <= 0.78 else 0.8 + 0.2 * ((p - 0.78) / 0.22)
        fade.putpixel((0, yy), round(min(1.0, a) * 255))
veil = Image.new("RGBA", (W, h), (0, 0, 0, 255))
photo = Image.composite(veil, photo.convert("RGBA"), fade.resize((W, h)))

band = photo.crop((0, 470 * DPR, W, 760 * DPR)).convert("RGBA")
d = ImageDraw.Draw(band)

x = 28 * DPR
fw = W - 56 * DPR
f16 = ImageFont.truetype(REG, 16 * DPR)
f13b = ImageFont.truetype(BOLD, 13 * DPR)
f16b = ImageFont.truetype(BOLD, 16 * DPR)


def field(top, glyph, placeholder, eye=False):
    d.rounded_rectangle([x, top, x + fw, top + 56 * DPR], radius=28 * DPR, fill=(255, 255, 255, 255))
    gx = x + 16 * DPR
    cy = top + 28 * DPR
    d.ellipse([gx, cy - 9 * DPR, gx + 20 * DPR, cy + 9 * DPR], outline=glyph, width=DPR)
    d.text((gx + 32 * DPR, cy - 10 * DPR), placeholder, font=f16, fill=DIM)
    if eye:
        ex = x + fw - 16 * DPR - 20 * DPR
        d.ellipse([ex, cy - 7 * DPR, ex + 20 * DPR, cy + 7 * DPR], outline=DIM, width=DPR)


t = 20 * DPR
field(t, PEOPLE, "Email address")
t += 56 * DPR + 14 * DPR
field(t, MONEY, "Password", eye=True)
t += 56 * DPR + 14 * DPR
link = "Forgot password?"
lw = d.textlength(link, font=f13b)
d.text((x + fw - lw + DPR, t + DPR), link, font=f13b, fill=(0, 0, 0, 154))
d.text((x + fw - lw, t), link, font=f13b, fill=GOLD)
t += 13 * DPR + 20 * DPR
d.rounded_rectangle([x, t, x + fw, t + 56 * DPR], radius=28 * DPR, fill=GOLD)
label = "Sign In"
d.text(((W - d.textlength(label, font=f16b)) / 2, t + 17 * DPR), label, font=f16b, fill=(0, 0, 0))

out = os.path.join(HERE, "login-forgot-link.png")
band.convert("RGB").save(out)
print("wrote", out)
