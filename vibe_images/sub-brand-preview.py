"""Computed preview of the guest/register subtitle: silver sentence, gold semibold brand name.

Real auth-bg.jpg cropped the way resizeMode cover crops it on a 393x852dp phone, real dp values
from each StyleSheet, 3x density. Arial stands in for the platform font.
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

h = 852 * DPR
w = round(BG.width * h / BG.height)
photo = BG.resize((w, h), Image.LANCZOS).crop(((w - W) // 2, 0, (w - W) // 2 + W, h))
band = photo.crop((0, 300 * DPR, W, 420 * DPR)).convert("RGBA")
d = ImageDraw.Draw(band)

# s.title: 34/800/white, lineHeight 40, marginBottom 10, then s.sub: 15/400/silver, lineHeight 21.
title = ImageFont.truetype(BOLD, 34 * DPR)
sub = ImageFont.truetype(REG, 15 * DPR)
subB = ImageFont.truetype(BOLD, 15 * DPR)
SILVER, GOLD, SHADOW = (199, 204, 209, 255), (251, 191, 36, 255), (0, 0, 0, 150)

x = 28 * DPR
y = 18 * DPR
for line in ("Great food", "delivered hot"):
    d.text((x + DPR, y + DPR), line, font=title, fill=SHADOW)
    d.text((x, y), line, font=title, fill=(255, 255, 255, 255))
    y += 40 * DPR

y += 10 * DPR
parts = [("Order from ", sub, SILVER), ("House of Ox", subB, GOLD), (" in minutes", sub, SILVER)]
cx = x
for text, font, fill in parts:
    d.text((cx + DPR, y + DPR), text, font=font, fill=SHADOW)
    d.text((cx, y), text, font=font, fill=fill)
    cx += d.textlength(text, font=font)

out = os.path.join(HERE, "sub-brand-gold.png")
band.convert("RGB").save(out)
print("wrote", out)
print("gold on this backdrop, sampled:", photo.getpixel((cx // DPR // 3, 380)), "brand glyph:", (251, 191, 36))
