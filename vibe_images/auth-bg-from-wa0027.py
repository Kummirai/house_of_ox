"""Auth backdrop from the real wing photo (IMG-20261212-WA0027).

Run from the customer/ directory:
    python ../vibe_images/auth-bg-from-wa0027.py mask                  # grass key diagnostic
    python ../vibe_images/auth-bg-from-wa0027.py                       # grade/bg comparison sheet
    python ../vibe_images/auth-bg-from-wa0027.py install [bg] [grade]  # writes assets/images/auth-bg.jpg
"""

import glob
import math
import os
import sys
import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageFont
from scipy import ndimage

SRC = "C:/Users/Me/Downloads/menu_and_images/*WA0027*.jpg"
OUT_ASSET = "assets/images/auth-bg.jpg"
OUT_SHEET = "../vibe_images/auth-bg-wa0027-grades.png"
OUT_MASK = "../vibe_images/auth-bg-wa0027-mask.png"
BOLD = "C:/Windows/Fonts/arialbd.ttf"
REG = "C:/Windows/Fonts/arial.ttf"

DPR = 2
W, H = 390, 844
PW, PH = W * DPR, H * DPR
ASSET_W, ASSET_H = 1080, 2340  # the phone viewport ratio; AuthBackdrop cover-crops from here
FADE_START = 0.66
BLACK, WHITE, GOLD, SILVER, SILVER_DIM = (0, 0, 0), (255, 255, 255), (251, 191, 36), (199, 204, 209), (138, 144, 153)

# soft / medium / strong: how far the frame is pulled toward the app's black-and-gold field.
GRADES = {
    "soft": dict(color=0.88, contrast=1.06, bright=0.86, red=(1.02, 2), blue=0.90, vig=0.22,
                 scrim=(0.40, 0.32)),
    "medium": dict(color=0.84, contrast=1.10, bright=0.78, red=(1.04, 3), blue=0.84, vig=0.30,
                   scrim=(0.52, 0.36)),
    "strong": dict(color=0.80, contrast=1.14, bright=0.68, red=(1.06, 4), blue=0.78, vig=0.38,
                   scrim=(0.62, 0.40)),
    # The falloff already blacks out the top of the frame, so the baked scrim and the brightness pull
    # both come down - otherwise the photo disappears behind the form.
    "clear": dict(color=0.92, contrast=1.06, bright=0.98, red=(1.03, 4), blue=0.94, vig=0.14,
                  scrim=(0.16, 0.20)),
}

# HERO and BRONZE_HERO from theme/accents.ts, so the removed area is the same field the app already
# paints behind the photo.
HERO_STOPS = [(0.0, (22, 24, 28)), (0.55, (35, 39, 46)), (1.0, (5, 6, 7))]
BRONZE_STOPS = [(0.0, (74, 50, 8)), (0.55, (43, 29, 5)), (1.0, (11, 9, 6))]

# How the lawn is handled. "kept" is the current behaviour; the rest cut the table out of the scene and
# drop it on the brand's dark field.
BGS = {
    "kept": None,
    "studio": dict(kind="studio", blur=0.022, line=(0.05, 0.52), gamma=1.0, glow=0.55, pool_y=0.56),
    "deep": dict(kind="studio", blur=0.030, line=(0.13, 0.62), gamma=1.35, glow=0.34, pool_y=0.64),
    "void": dict(kind="field", stops=HERO_STOPS, glow=0.16, feather=4),
    "bronze": dict(kind="field", stops=BRONZE_STOPS, glow=0.45, feather=4),
    "crisp": dict(kind="studio", blur=0.011, line=(0.10, 0.58), gamma=1.25, glow=0.40, pool_y=0.62),
    # The wide shot leaves the free band empty, so these push in on the wings and start the falloff
    # higher: the lit glaze lands between the subtitle and the email field instead of under the pills.
    "near": dict(kind="studio", zoom=1.34, cy=0.55, blur=0.013, line=(0.03, 0.44), gamma=1.15,
                 glow=0.45, pool_y=0.56),
    "tight": dict(kind="studio", zoom=1.62, cy=0.58, blur=0.016, line=(0.02, 0.40), gamma=1.20,
                  glow=0.40, pool_y=0.54),
    "bokeh": dict(kind="bokeh", blur=0.075, gain=0.34, feather=6, glow=0.30, stops=BRONZE_STOPS),
}


def font(path, size):
    return ImageFont.truetype(path, int(size * DPR))


def cover(im, w, h, y_bias=0.0):
    s = max(w / im.width, h / im.height)
    im = im.resize((math.ceil(im.width * s), math.ceil(im.height * s)), Image.LANCZOS)
    x, y = (im.width - w) / 2, (im.height - h) / 2
    y += (im.height - h) * y_bias
    return im.crop((x, y, x + w, y + h))


def frame(im, w, h, zoom=1.0, cy=0.5):
    """Zoomed cover. Only about a fifth of the login screen is free background - the rest sits behind
    the pills, the gold button and the headline - so the lit part of the food has to be placed in the
    band between the subtitle and the first field rather than left where the wide shot put it."""
    s = max(w / im.width, h / im.height) * zoom
    im = im.resize((math.ceil(im.width * s), math.ceil(im.height * s)), Image.LANCZOS)
    x = (im.width - w) / 2
    y = min(max(im.height * cy - h / 2, 0), im.height - h)
    return im.crop((x, y, x + w, y + h))


def grade(im, g):
    im = ImageEnhance.Color(im).enhance(g["color"])
    im = ImageEnhance.Contrast(im).enhance(g["contrast"])
    im = ImageEnhance.Brightness(im).enhance(g["bright"])
    # A warm curve, so the white platter reads cream rather than clinical, and the sun-lit grass
    # loses the cold cast that fights the black field.
    rk, ro = g["red"]
    tables = [[min(255, int(v * rk + ro)) for v in range(256)], list(range(256)),
              [int(v * g["blue"]) for v in range(256)]]
    return im.point([c for t in tables for c in t])


def vignette(im, amount):
    mask = Image.new("L", im.size, 0)
    d = ImageDraw.Draw(mask)
    d.ellipse([-im.width * 0.25, -im.height * 0.12, im.width * 1.25, im.height * 1.12], fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(120)).point(lambda v: int((255 - v) * amount))
    return Image.composite(Image.new("RGB", im.size, BLACK), im, mask)


def scrim(im, amount, stop_at):
    """Baked into the asset: AuthBackdrop only fades the bottom, and the headline is white, so the
    top of the frame has to arrive dark or "Welcome back" sits on sunlit grass."""
    stop = int(im.height * stop_at)
    layer = Image.new("L", (1, im.height))
    for yy in range(im.height):
        layer.putpixel((0, yy), int(255 * amount * (1 - yy / stop)) if yy < stop else 0)
    return Image.composite(Image.new("RGB", im.size, BLACK), im, layer.resize(im.size))


# ---- the matte -----------------------------------------------------------------------------------
# PIL's H runs 0-255. The subject is the only warm-saturated or neutral-bright thing in the frame -
# glazed wings, chips, board, white ceramic - so its inverse is the lawn, the hedge and the wall.
def subject_key(im):
    hsv = np.asarray(im.convert("HSV")).astype(np.int16)
    h, s, v = hsv[..., 0], hsv[..., 1], hsv[..., 2]
    food = (h <= 35) & (s >= 85) & (v >= 35)
    ceramic = (s <= 62) & (v >= 145)
    subj = ndimage.binary_closing(food | ceramic, structure=np.ones((9, 9), bool))
    return ndimage.binary_fill_holes(subj)


def background_mask(im):
    """Sunlit grass tips are the same amber as the glaze, so the hue key alone leaves the lawn
    speckled. The closing stitches those tips into one band, and the opening keeps the band off the
    masses that are actually the subject - the bowls, the wings, the board - which are far thicker than
    any blade. Then only the part that reaches an edge of the frame is taken, so the shadow on the
    paper and the dark between two wings never become holes in the food."""
    subj = subject_key(im)
    mass = ndimage.binary_opening(subj, structure=np.ones((21, 21), bool))
    band = ndimage.binary_closing(~subj, structure=np.ones((31, 31), bool)) & ~mass
    lab, n = ndimage.label(band, structure=np.ones((3, 3), bool))
    pad = max(2, int(min(im.size) * 0.012))
    edge = np.unique(np.concatenate([lab[:pad, :].ravel(), lab[-pad:, :].ravel(),
                                     lab[:, :pad].ravel(), lab[:, -pad:].ravel()]))
    keep = np.isin(lab, edge[edge > 0])
    keep = ndimage.binary_opening(keep, structure=np.ones((7, 7), bool))
    return ndimage.binary_closing(keep, structure=np.ones((7, 7), bool))


def brand_field(size, glow, stops=BRONZE_STOPS):
    """The brand's dark hero, diagonal, with a warm pool behind the subject so the cut-out sits in a
    lit space rather than on a flat rectangle."""
    w, h = size
    t = np.linspace(0, 1, h)[:, None] * 0.72 + np.linspace(0, 1, w)[None, :] * 0.28
    ch = np.zeros((h, w, 3), np.float32)
    for c in range(3):
        xs = [s[0] for s in stops]
        ys = [s[1][c] for s in stops]
        ch[..., c] = np.interp(t, xs, ys)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    r = np.sqrt(((xx - w * 0.5) / (w * 0.85)) ** 2 + ((yy - h * 0.52) / (h * 0.5)) ** 2)
    pool = np.clip(1 - r, 0, 1)[:, :, None] ** 2
    ch += np.array([96.0, 66.0, 14.0]) * glow * pool
    return Image.fromarray(np.clip(ch, 0, 255).astype(np.uint8), "RGB")


def studio_back(im, cfg):
    """No matte: the frame falls off to black from the top, which is how the reference shots are graded
    and what survives grass blades that share the glaze's amber. Only the part that is going dark is
    softened - the lit food keeps its own detail, or the whole screen reads as a blur."""
    w, h = im.size
    soft = im.filter(ImageFilter.GaussianBlur(w * cfg["blur"]))
    yy = np.linspace(0, 1, h)[:, None]
    t = np.clip((yy - cfg["line"][0]) / (cfg["line"][1] - cfg["line"][0]), 0, 1)
    t = t * t * (3 - 2 * t)
    xx = np.linspace(0, 1, w)[None, :]
    side = np.clip((np.minimum(xx, 1 - xx) - 0.02) / 0.34, 0, 1) ** 0.7
    gain = np.clip(t * (0.45 + 0.55 * side), 0, 1) ** cfg["gamma"]
    alpha = Image.fromarray((gain * 255).astype(np.uint8), "L").filter(ImageFilter.GaussianBlur(4))
    arr = np.asarray(Image.composite(im, soft, alpha), np.float32) * gain[..., None]
    gy, gx = np.mgrid[0:h, 0:w].astype(np.float32)
    r = np.sqrt(((gx - w * 0.5) / (w * 0.95)) ** 2 + ((gy - h * cfg["pool_y"]) / (h * 0.30)) ** 2)
    arr += np.array([74.0, 50.0, 13.0]) * cfg["glow"] * np.clip(1 - r, 0, 1)[:, :, None] ** 2
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB")


def replace_bg(im, cfg):
    if not cfg:
        return im, None
    if cfg["kind"] == "studio":
        return studio_back(im, cfg), None
    m = Image.fromarray((background_mask(im) * 255).astype(np.uint8), "L")
    m = m.filter(ImageFilter.GaussianBlur(cfg["feather"]))
    if cfg["kind"] == "bokeh":
        # Keep the lawn's own light, just out of focus and pushed to the brand's dark end, so the
        # replaced area still reads as a photograph rather than a painted panel.
        base = im.filter(ImageFilter.GaussianBlur(max(im.size) * cfg["blur"]))
        base = ImageEnhance.Brightness(base).enhance(cfg["gain"])
        base = ImageEnhance.Color(base).enhance(0.45)
        base = base.point(lambda v: min(255, int(v * 1.06 + 3)))
    else:
        base = brand_field(im.size, cfg["glow"], cfg["stops"])
    out = Image.composite(base, im, m)
    return out, m


def build(g, size, bg="bronze"):
    cfg = BGS[bg] or {}
    im = frame(Image.open(glob.glob(SRC)[0]), *size, cfg.get("zoom", 1.0), cfg.get("cy", 0.5))
    im, _ = replace_bg(im, BGS[bg])
    return scrim(vignette(grade(im, g), g["vig"]), g["scrim"][0], g["scrim"][1])


# ---- the mock, so the grade is judged where it will actually sit -------------------------------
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


def pill(d, y, h=56, fill=WHITE, text=None, fnt=None, col=BLACK, right=False):
    d.rounded_rectangle([28 * DPR, y * DPR, (W - 28) * DPR, (y + h) * DPR], radius=28 * DPR, fill=fill)
    if text:
        w = d.textlength(text, font=fnt) / DPR
        x = (W - w) / 2 if not right else W - 28 - w - 16
        d.text((x * DPR, (y + (h - 20) / 2) * DPR), text, font=fnt, fill=col)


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


def panel(img, label):
    img = fade(img)
    ui(ImageDraw.Draw(img))
    return img, label


if "mask" in sys.argv:
    crop = cover(Image.open(glob.glob(SRC)[0]), ASSET_W, ASSET_H)
    keep = background_mask(crop)
    conn = Image.fromarray((keep * 255).astype(np.uint8), "L")
    over = Image.blend(crop, Image.new("RGB", crop.size, (255, 40, 40)), 0.45)
    over = Image.composite(over, crop, conn.filter(ImageFilter.GaussianBlur(3)))
    cells = [("crop", crop), ("matte", over)]
    for name in ("void", "bronze", "bokeh"):
        cells.append((name, replace_bg(crop, BGS[name])[0]))
    cw, chh = 300, 650
    sheet = Image.new("RGB", (len(cells) * (cw + 14) + 14, chh + 40), (238, 239, 241))
    d = ImageDraw.Draw(sheet)
    for i, (name, im) in enumerate(cells):
        im = im.resize((cw, chh), Image.LANCZOS)
        sheet.paste(im, (14 + i * (cw + 14), 34))
        d.text((14 + i * (cw + 14), 12), name, font=ImageFont.truetype(BOLD, 16), fill=(30, 32, 36))
    sheet.save(OUT_MASK)
    print("wrote", OUT_MASK, sheet.size)
    zoom = [c for c in cells if c[0] in ("crop", "matte", "void", "bronze")]
    cw2 = 540
    ch2 = int(cw2 * 0.45 * ASSET_H / ASSET_W)
    zs = Image.new("RGB", (len(zoom) * (cw2 + 14) + 14, ch2 + 40), (238, 239, 241))
    zd = ImageDraw.Draw(zs)
    for i, (name, im) in enumerate(zoom):
        top = im.crop((0, 0, im.width, int(im.height * 0.45))).resize((cw2, ch2), Image.LANCZOS)
        zs.paste(top, (14 + i * (cw2 + 14), 34))
        zd.text((14 + i * (cw2 + 14), 12), name, font=ImageFont.truetype(BOLD, 16), fill=(30, 32, 36))
    zs.save(OUT_MASK.replace(".png", "-zoom.png"))
    print("wrote", OUT_MASK.replace(".png", "-zoom.png"), zs.size)
elif "install" in sys.argv:
    bg = sys.argv[sys.argv.index("install") + 1] if len(sys.argv) > sys.argv.index("install") + 1 else "bronze"
    gk = sys.argv[sys.argv.index("install") + 2] if len(sys.argv) > sys.argv.index("install") + 2 else "medium"
    final = build(GRADES[gk], (ASSET_W, ASSET_H), bg)
    final.save(OUT_ASSET, quality=82, optimize=True, progressive=True)
    print("wrote", OUT_ASSET, final.size, "bg", bg, "grade", gk,
          round(os.path.getsize(OUT_ASSET) / 1024), "KB")
else:
    combos = [("near", "clear"), ("tight", "clear"), ("near", "medium"), ("crisp", "clear")]
    GAP = 18
    sheet = Image.new("RGB", (len(combos) * PW + (len(combos) + 1) * GAP, PH + 34 * 2), (238, 239, 241))
    d = ImageDraw.Draw(sheet)
    for i, (bg, gk) in enumerate(combos):
        img, _ = panel(build(GRADES[gk], (PW, PH), bg), bg)
        x = GAP + i * (PW + GAP)
        sheet.paste(img, (x, 34 * 2))
        d.text((x + 4, 12), f"bg {bg}  -  grade {gk}", font=ImageFont.truetype(BOLD, 16), fill=(30, 32, 36))
    sheet.save(OUT_SHEET)
    print("wrote", OUT_SHEET, sheet.size)
