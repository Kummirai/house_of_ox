"""Auth backdrop from the fufu/beans/grilled-meat plate (IMG-20261212-WA0015).

The plate is cut out of the white counter and re-laid on a dark studio field, positioned for the
login screen's free band rather than for the source frame's aspect.

Run from the customer/ directory:
    python ../vibe_images/auth-bg-plate.py             # asset preview + login mock
    python ../vibe_images/auth-bg-plate.py matte       # matte diagnostic
    python ../vibe_images/auth-bg-plate.py install     # writes assets/images/auth-bg.jpg
"""

import glob
import math
import os
import sys
import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageFont
from scipy import ndimage

SRC = "C:/Users/Me/Downloads/menu_and_images/IMG-20261212-WA0015.jpg"
OUT_ASSET = "assets/images/auth-bg.jpg"
OUT_PREVIEW = "../vibe_images/auth-bg-plate.png"
OUT_MATTE = "../vibe_images/auth-bg-plate-matte.png"
BOLD = "C:/Windows/Fonts/arialbd.ttf"
REG = "C:/Windows/Fonts/arial.ttf"

DPR = 2
W, H = 390, 844
PW, PH = W * DPR, H * DPR
ASSET_W, ASSET_H = 1080, 2340
FADE_START = 0.66
BLACK, WHITE, GOLD, SILVER, SILVER_DIM = (0, 0, 0), (255, 255, 255), (251, 191, 36), (199, 204, 209), (138, 144, 153)

# The plate occupies this fraction of the frame width and this fraction down the frame.
SCALE = 1.06
CENTRE_Y = 0.50
# The counter is a warm light grey; the fufu is brighter still and the plate is far darker, so the
# band below isolates the worktop without touching either.
COUNTER = dict(s_max=78, v_min=108)


def font(path, size):
    return ImageFont.truetype(path, int(size * DPR))


def counter_key(im):
    a = np.asarray(im.convert("HSV")).astype(np.int16)
    s, v = a[..., 1], a[..., 2]
    return (s <= COUNTER["s_max"]) & (v >= COUNTER["v_min"])


def matte(im):
    """The worktop, minus the plate. The key alone is not enough: the fufu ball and the white bowl are
    the same bright, low-saturation tone as the counter, so they key out with it. The plate is a dark
    mass that encloses both, so the mass is taken first, its holes filled, and subtracted - which also
    removes the cast shadow, since the shadow is dark and touches the rim."""
    key = counter_key(im)
    mass = ndimage.binary_opening(~key, structure=np.ones((25, 25), bool))
    disc = ndimage.binary_fill_holes(mass)
    lab, n = ndimage.label(key, structure=np.ones((3, 3), bool))
    pad = max(3, int(min(im.size) * 0.015))
    edge = np.unique(np.concatenate([lab[:pad, :].ravel(), lab[-pad:, :].ravel(),
                                     lab[:, :pad].ravel(), lab[:, -pad:].ravel()]))
    keep = ndimage.binary_closing(np.isin(lab, edge[edge > 0]), structure=np.ones((9, 9), bool))
    return keep & ~disc


def subject(im):
    """(rgb image, alpha as an L image) for whatever the matte leaves standing.

    Only the largest blob counts. The photo is vignetted, so the dark worktop along the frame edge
    fails the counter key and would otherwise be pasted as a grey rectangle around the plate."""
    bg = matte(im)
    fg = ndimage.binary_opening(~bg, structure=np.ones((5, 5), bool))
    lab, n = ndimage.label(fg, structure=np.ones((3, 3), bool))
    if n > 1:
        sizes = ndimage.sum(np.ones_like(lab), lab, range(1, n + 1))
        fg = lab == (int(np.argmax(sizes)) + 1)
    fg = ndimage.binary_fill_holes(fg)
    m = Image.fromarray(fg.astype(np.uint8) * 255, "L").filter(ImageFilter.GaussianBlur(2))
    # Choke the edge inward so no bright counter rim is left around the plate.
    m = m.point(lambda v: int(max(0, v - 26)))
    return im, m


def field(size):
    """Near-black with a soft top light and a faint floor, the way the reference shot is lit."""
    w, h = size
    y = np.linspace(0, 1, h)[:, None]
    stops = [(0.0, (13, 14, 17)), (0.42, (26, 28, 33)), (0.62, (17, 18, 22)), (1.0, (5, 6, 7))]
    ch = np.zeros((h, w, 3), np.float32)
    for c in range(3):
        ch[..., c] = np.interp(y, [s[0] for s in stops], [s[1][c] for s in stops])
    gy, gx = np.mgrid[0:h, 0:w].astype(np.float32)
    bloom = np.clip(1 - np.sqrt(((gx - w * 0.66) / (w * 0.85)) ** 2 + ((gy - h * 0.06) / (h * 0.42)) ** 2), 0, 1) ** 2
    ch += np.array([26.0, 28.0, 34.0]) * bloom[..., None]
    pool = np.clip(1 - np.sqrt(((gx - w * 0.5) / (w * 0.78)) ** 2 + ((gy - h * CENTRE_Y) / (h * 0.26)) ** 2), 0, 1) ** 2
    ch += np.array([46.0, 30.0, 10.0]) * 0.55 * pool[..., None]
    return Image.fromarray(np.clip(ch, 0, 255).astype(np.uint8), "RGB")


def build(size):
    w, h = size
    src = Image.open(SRC).convert("RGB")
    im, alpha = subject(src)
    box = alpha.getbbox()
    pad = int(min(box[2] - box[0], box[3] - box[1]) * 0.03)
    box = (max(0, box[0] - pad), max(0, box[1] - pad), min(im.width, box[2] + pad), min(im.height, box[3] + pad))
    sub, sub_a = im.crop(box), alpha.crop(box)

    sw = int(w * SCALE)
    sh = int(sub.height * sw / sub.width)
    sub = sub.resize((sw, sh), Image.LANCZOS)
    sub_a = sub_a.resize((sw, sh), Image.LANCZOS)
    # The plate is lit by flat daylight; the field is a low-key scene, so the cut-out is warmed and
    # given a little more contrast before it is placed.
    sub = ImageEnhance.Contrast(sub).enhance(1.10)
    sub = sub.point([min(255, int(v * 1.03 + 2)) for v in range(256)] + list(range(256))
                    + [int(v * 0.90) for v in range(256)])

    out = field(size)
    x = (w - sw) // 2
    y = int(h * CENTRE_Y - sh / 2)

    # Contact shadow: the plate's own silhouette, squashed onto the floor under it. Blurred inside a
    # margin first, or the blur is cut by the mask's own border and leaves a hard rectangle.
    a = np.asarray(sub_a, np.float32) / 255
    shh = max(1, int(sh * 0.30))
    sh_mask = Image.fromarray((a * 255).astype(np.uint8), "L").resize((sw, shh), Image.LANCZOS)
    marg = 80
    staged = Image.new("L", (sw + marg * 2, shh + marg * 2), 0)
    staged.paste(sh_mask, (marg, marg))
    staged = staged.filter(ImageFilter.GaussianBlur(26)).crop((marg, marg, marg + sw, marg + shh))
    dark = Image.new("RGB", out.size, (0, 0, 0))
    layer = Image.new("L", out.size, 0)
    layer.paste(staged, (x + int(sw * 0.04), y + int(sh * 0.80)))
    out = Image.composite(dark, out, layer.point(lambda v: int(v * 0.85)))

    # Reflection on the floor, fading out fast.
    refl, ra = sub.transpose(Image.FLIP_TOP_BOTTOM), sub_a.transpose(Image.FLIP_TOP_BOTTOM)
    rh = min(int(sh * 0.34), h - y - sh)
    if rh > 4:
        refl = refl.crop((0, refl.height - rh, refl.width, refl.height)).filter(ImageFilter.GaussianBlur(6))
        ra = ra.crop((0, ra.height - rh, ra.width, ra.height))
        ramp = np.linspace(0.30, 0.0, rh)[:, None]
        ra = Image.fromarray(np.clip(np.asarray(ra, np.float32) * ramp, 0, 255).astype(np.uint8), "L")
        out.paste(refl, (x, y + sh), ra)

    out.paste(sub, (x, y), sub_a)
    return out


# ---- the mock, so the composite is judged where it will actually sit ----------------------------
def fade(im):
    layer = Image.new("L", (1, PH))
    top = int(PH * FADE_START)
    span = PH - top
    for yy in range(PH):
        a = 0.0
        if yy > top:
            t = (yy - top) / span
            a = 0.8 * t / 0.78 if t < 0.78 else min(1.0, 0.8 + 0.2 * (t - 0.78) / 0.22)
        layer.putpixel((0, yy), int(255 * a))
    return Image.composite(Image.new("RGB", (PW, PH), BLACK), im, layer.resize((PW, PH)))


def pill(d, y, h=56, fill=WHITE, text=None, fnt=None, col=BLACK):
    d.rounded_rectangle([28 * DPR, y * DPR, (W - 28) * DPR, (y + h) * DPR], radius=28 * DPR, fill=fill)
    if text:
        w = d.textlength(text, font=fnt) / DPR
        d.text(((W - w) / 2 * DPR, (y + (h - 20) / 2) * DPR), text, font=fnt, fill=col)


def ui(d):
    d.rounded_rectangle([28 * DPR, 68 * DPR, 74 * DPR, 114 * DPR], radius=12 * DPR, fill=BLACK,
                        outline=(60, 60, 60))
    d.text((82 * DPR, 78 * DPR), "Kapuka Food", font=font(BOLD, 17), fill=WHITE)
    d.text((28 * DPR, 158 * DPR), "Welcome", font=font(BOLD, 34), fill=WHITE)
    d.text((28 * DPR, 198 * DPR), "back", font=font(BOLD, 34), fill=WHITE)
    d.text((28 * DPR, 248 * DPR), "Sign in to your account", font=font(REG, 15), fill=SILVER)
    y = 340
    for label in ["Email address", "Password"]:
        pill(d, y)
        d.ellipse([46 * DPR, (y + 20) * DPR, 58 * DPR, (y + 32) * DPR], fill=SILVER_DIM)
        d.text((70 * DPR, (y + 18) * DPR), label, font=font(BOLD, 16), fill=SILVER_DIM)
        y += 70
    d.text(((W - 28 - d.textlength("Forgot password?", font=font(BOLD, 13)) / DPR) * DPR, (y + 2) * DPR),
           "Forgot password?", font=font(BOLD, 13), fill=GOLD)
    y += 42
    pill(d, y, fill=GOLD, text="Sign In", fnt=font(BOLD, 16), col=BLACK)
    y += 74
    d.line([28 * DPR, (y + 7) * DPR, 168 * DPR, (y + 7) * DPR], fill=(120, 124, 130), width=DPR)
    d.line([(W - 168) * DPR, (y + 7) * DPR, (W - 28) * DPR, (y + 7) * DPR], fill=(120, 124, 130), width=DPR)
    d.text(((W / 2 - 6) * DPR, y * DPR), "or", font=font(BOLD, 13), fill=SILVER)
    y += 31
    pill(d, y, text="Continue with Google", fnt=font(BOLD, 16), col=BLACK)
    y += 74
    d.text(((W / 2 - 84) * DPR, y * DPR), "Don't have an account? Sign up", font=font(REG, 14), fill=SILVER)


if "matte" in sys.argv:
    src = Image.open(SRC).convert("RGB")
    bg = Image.fromarray((matte(src) * 255).astype(np.uint8), "L").convert("RGB")
    _, a = subject(src)
    over = Image.blend(src, Image.new("RGB", src.size, (255, 40, 40)), 0.5)
    over = Image.composite(over, src, a.filter(ImageFilter.GaussianBlur(2)))
    cells = [("source", src), ("removed", bg), ("kept", over)]
    cw, chh = 420, 315
    sheet = Image.new("RGB", (len(cells) * (cw + 14) + 14, chh + 40), (238, 239, 241))
    d = ImageDraw.Draw(sheet)
    for i, (name, im) in enumerate(cells):
        sheet.paste(im.resize((cw, chh), Image.LANCZOS), (14 + i * (cw + 14), 34))
        d.text((14 + i * (cw + 14), 12), name, font=ImageFont.truetype(BOLD, 16), fill=(30, 32, 36))
    sheet.save(OUT_MATTE)
    print("wrote", OUT_MATTE, sheet.size)
elif "install" in sys.argv:
    final = build((ASSET_W, ASSET_H))
    final.save(OUT_ASSET, quality=84, optimize=True, progressive=True)
    print("wrote", OUT_ASSET, final.size, round(os.path.getsize(OUT_ASSET) / 1024), "KB")
else:
    asset = build((ASSET_W, ASSET_H))
    mock = fade(build((PW, PH)))
    ui(ImageDraw.Draw(mock))
    aw, ah = 470, int(470 * ASSET_H / ASSET_W)
    sheet = Image.new("RGB", (aw + PW + 40, max(ah, PH) + 40), (238, 239, 241))
    d = ImageDraw.Draw(sheet)
    sheet.paste(asset.resize((aw, ah), Image.LANCZOS), (20, 34))
    sheet.paste(mock, (aw + 40, 20))
    d.text((20, 12), "asset 1080x2340", font=ImageFont.truetype(BOLD, 16), fill=(30, 32, 36))
    d.text((aw + 40, 0), "login screen", font=ImageFont.truetype(BOLD, 16), fill=(30, 32, 36))
    sheet.save(OUT_PREVIEW)
    print("wrote", OUT_PREVIEW, sheet.size)
