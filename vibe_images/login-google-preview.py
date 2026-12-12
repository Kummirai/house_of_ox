"""Computed preview of the sign-in screen with the Google block reinstated.

Backdrop is the real assets/images/auth-bg.jpg cropped the way resizeMode cover crops it, with
AuthBackdrop's own black fade composited on top. Every dp value comes from src/app/auth/login.tsx:
brand 46 + gap 44, title 34/40 two lines, sub 15/21, form gap 14 + marginBottom 20, fields 56/radius
28, forgot link 13/600 gold, Sign In 56/radius 28 gold, divider 18/18 with a 13/600 silver label,
Google pill 56/radius 28 white with a 20dp mark, sign-up link 14 + marginTop 18. The column is
space-between, so the bottom block is pinned above paddingBottom = 12% of height + insets.bottom.
Ionicons and the Google G are drawn as simple shapes, not the real outlines.
"""
from PIL import Image, ImageDraw, ImageFont
import os

HERE = os.path.dirname(os.path.abspath(__file__))
CUST = os.path.join(os.path.dirname(HERE), "customer")
DPR = 3
REG = "C:/Windows/Fonts/arial.ttf"
BOLD = "C:/Windows/Fonts/arialbd.ttf"
GOLD = (251, 191, 36)
SILVER = (199, 204, 209)
DIM = (138, 144, 153)
WHITE = (255, 255, 255)
BLACK = (0, 0, 0)
PEOPLE = (15, 118, 110)
MONEY = (202, 138, 4)
GCOL = {"R": (234, 67, 53), "Y": (251, 191, 5), "G": (52, 168, 83), "B": (66, 133, 244)}


def screen(ww, hh, insets_top, insets_bottom, with_google):
    W, H = ww * DPR, hh * DPR
    BG = Image.open(os.path.join(CUST, "assets", "images", "auth-bg.jpg")).convert("RGB")
    w = round(BG.width * H / BG.height)
    img = BG.resize((w, H), Image.LANCZOS).crop(((w - W) // 2, 0, (w - W) // 2 + W, H)).convert("RGBA")
    top = round(0.66 * H)
    fade = Image.new("L", (1, H), 0)
    for yy in range(H):
        if yy < top:
            fade.putpixel((0, yy), 0)
        else:
            p = (yy - top) / (H - top)
            a = 0.8 * (p / 0.78) if p <= 0.78 else 0.8 + 0.2 * ((p - 0.78) / 0.22)
            fade.putpixel((0, yy), round(min(1.0, a) * 255))
    img = Image.composite(Image.new("RGBA", (W, H), (0, 0, 0, 255)), img, fade.resize((W, H)))
    d = ImageDraw.Draw(img)

    x = 28 * DPR
    fw = W - 56 * DPR
    f34b = ImageFont.truetype(BOLD, 34 * DPR)
    f17b = ImageFont.truetype(BOLD, 17 * DPR)
    f15 = ImageFont.truetype(REG, 15 * DPR)
    f16 = ImageFont.truetype(REG, 16 * DPR)
    f16b = ImageFont.truetype(BOLD, 16 * DPR)
    f13b = ImageFont.truetype(BOLD, 13 * DPR)
    f14 = ImageFont.truetype(REG, 14 * DPR)
    f14b = ImageFont.truetype(BOLD, 14 * DPR)

    # ---- top block
    ty = (insets_top + 68) * DPR
    d.rounded_rectangle([x, ty, x + 46 * DPR, ty + 46 * DPR], radius=14 * DPR, fill=BLACK)
    d.text((x + 58 * DPR, ty + 10 * DPR), "House of Ox", font=f17b, fill=WHITE)
    ty += (46 + 44) * DPR
    d.text((x, ty), "Welcome", font=f34b, fill=WHITE)
    d.text((x, ty + 40 * DPR), "back", font=f34b, fill=WHITE)
    ty += 80 * DPR + 10 * DPR
    d.text((x, ty), "Sign in to your account", font=f15, fill=SILVER)
    top_block = (insets_top + 68 + 46 + 44 + 90 + 21) * DPR

    # ---- bottom block, measured then pinned above the padding
    items = []
    items.append(("field", 56, PEOPLE, "Email address", False))
    items.append(("field", 56, MONEY, "Password", True))
    items.append(("forgot", 18, None, None, False))
    form_h = sum(i[1] for i in items) + 14 * 2 * DPR + 20 * DPR
    btn_h = 56 * DPR
    div_h = (18 + 15 + 18) * DPR if with_google else 0
    google_h = 56 * DPR if with_google else 0
    link_h = (18 + 16) * DPR
    bottom_h = form_h + btn_h + div_h + google_h + link_h

    pad_bottom = (round(hh * 0.12) if hh >= 760 else 40) + insets_bottom
    by = H - pad_bottom * DPR - bottom_h
    gap = (by - top_block) / DPR

    for kind, hgt, glyph, text, eye in items:
        if kind == "field":
            d.rounded_rectangle([x, by, x + fw, by + hgt * DPR], radius=28 * DPR, fill=WHITE)
            cy = by + hgt * DPR // 2
            d.ellipse([x + 16 * DPR, cy - 9 * DPR, x + 36 * DPR, cy + 9 * DPR], outline=glyph, width=DPR)
            d.text((x + 48 * DPR, cy - 11 * DPR), text, font=f16, fill=DIM)
            if eye:
                ex = x + fw - 36 * DPR
                d.ellipse([ex, cy - 7 * DPR, ex + 20 * DPR, cy + 7 * DPR], outline=DIM, width=DPR)
            by += hgt * DPR + 14 * DPR
        else:
            d.text((x + fw - 12 * DPR - 120 * DPR, by), "Forgot password?", font=f13b, fill=GOLD)
            by += hgt * DPR + 20 * DPR

    d.rounded_rectangle([x, by, x + fw, by + btn_h], radius=28 * DPR, fill=GOLD)
    bb = d.textbbox((0, 0), "Sign In", font=f16b)
    d.text((x + (fw - (bb[2] - bb[0])) / 2, by + (btn_h - (bb[3] - bb[1])) / 2 - bb[1]), "Sign In",
           font=f16b, fill=BLACK)
    by += btn_h

    if with_google:
        by += 18 * DPR
        d.line([x, by + 7 * DPR, x + fw * 0.42, by + 7 * DPR], fill=(199, 204, 209, 82), width=DPR)
        d.line([x + fw * 0.58, by + 7 * DPR, x + fw, by + 7 * DPR], fill=(199, 204, 209, 82), width=DPR)
        bb = d.textbbox((0, 0), "or", font=f13b)
        d.text((x + (fw - (bb[2] - bb[0])) / 2, by), "or", font=f13b, fill=SILVER)
        by += (15 + 18) * DPR
        d.rounded_rectangle([x, by, x + fw, by + google_h], radius=28 * DPR, fill=WHITE)
        cy = by + google_h // 2
        r = 10 * DPR
        cx = x + fw / 2 - (d.textbbox((0, 0), "Continue with Google", font=f16b)[2] + 10 * DPR + 2 * r) / 2
        for i, col in enumerate([GCOL["R"], GCOL["Y"], GCOL["G"], GCOL["B"]]):
            d.pieslice([cx - r, cy - r, cx + r, cy + r], i * 90 - 45, (i + 1) * 90 - 45, fill=col)
        d.ellipse([cx - r * 0.45, cy - r * 0.45, cx + r * 0.45, cy + r * 0.45], fill=WHITE)
        d.text((cx + r + 10 * DPR, cy - 11 * DPR), "Continue with Google", font=f16b, fill=BLACK)
        by += google_h

    by += 18 * DPR
    t1, t2 = "Don't have an account? ", "Sign up"
    bb1 = d.textbbox((0, 0), t1, font=f14)
    cx = x + (fw - bb1[2] - d.textbbox((0, 0), t2, font=f14b)[2]) / 2
    d.text((cx, by), t1, font=f14, fill=SILVER)
    d.text((cx + bb1[2], by), t2, font=f14b, fill=WHITE)
    return img, round(gap), round(bottom_h / DPR), round((H - pad_bottom * DPR - bottom_h + bottom_h) / DPR)


for hh in (852, 740, 640):
    for google in (False, True):
        img, gap, bh, _ = screen(393, hh, 24, 21, google)
        tag = "google" if google else "no-google"
        print(f"{hh}dp  bottom block {bh}dp  empty band between headline and form {gap}dp  {'FITS' if gap > 0 else 'OVERFLOWS'}")
        if hh == 852 and google:
            img.convert("RGB").save(os.path.join(HERE, "login-google-reinstated.png"))
            print("  wrote login-google-reinstated.png")
