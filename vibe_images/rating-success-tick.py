import math
from PIL import Image, ImageDraw, ImageFont

DPR = 2
BOLD = "C:/Windows/Fonts/arialbd.ttf"
KITCHEN = (58, 119, 23)
WASH = tuple(round(255 - 0.10 * (255 - c)) for c in KITCHEN)
CARD_W, PAD = 300, 32
HALO, DISC, RING = 132, 96, 3

# Mirrors TICK_ARMS in tracking.tsx: coordinates sit inside the disc's border box (90x90).
ARMS = [
    {"left": 25, "top": 42, "width": 19, "rotate": 45, "range": (0.0, 0.45)},
    {"left": 38, "top": 55, "width": 37, "rotate": -47, "range": (0.35, 1.0)},
]
THICK = 8
INNER = DISC - 2 * RING

f_title = ImageFont.truetype(BOLD, int(22 * DPR))
f_sub = ImageFont.truetype("C:/Windows/Fonts/arial.ttf", int(14 * DPR))


def pop(t):  # spring: friction 5, tension 150
    if t <= 0:
        return 0.0
    w, z = math.sqrt(150), 5 / (2 * math.sqrt(150))
    wd = w * math.sqrt(1 - z * z)
    return 1 - math.exp(-z * w * t) * (math.cos(wd * t) + (z * w / wd) * math.sin(wd * t))


def draw_frac(t):  # timing: delay 200ms, duration 460ms
    x = max(0.0, min(1.0, (t - 0.20) / 0.46))
    return 1 - (1 - x) ** 3


def badge(p, frac):
    """Halo, disc and both arms at their animated scaleX, drawn at full size then shrunk by pop."""
    S = int(HALO * DPR) + 8
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx = cy = S / 2
    halo = HALO * DPR / 2
    d.ellipse([cx - halo, cy - halo, cx + halo, cy + halo], fill=WASH)
    disc = DISC * DPR / 2
    d.ellipse([cx - disc, cy - disc, cx + disc, cy + disc], fill=(255, 255, 255),
              outline=KITCHEN, width=int(RING * DPR))
    ox, oy = cx - INNER * DPR / 2, cy - INNER * DPR / 2
    for arm in ARMS:
        lo, hi = arm["range"]
        a = max(0.0, min(1.0, (frac - lo) / (hi - lo)))
        length = arm["width"] * DPR * a
        if length <= 0.4:
            continue
        big = int(2 * (arm["width"] + THICK) * DPR) + 8
        layer = Image.new("RGBA", (big, big), (0, 0, 0, 0))
        ld = ImageDraw.Draw(layer)
        c, t = big / 2, THICK * DPR
        ld.rounded_rectangle([c, c - t / 2, c + length, c + t / 2], radius=t / 2, fill=KITCHEN)
        # RN rotates clockwise on screen, PIL counter-clockwise.
        layer = layer.rotate(-arm["rotate"], resample=Image.BICUBIC, center=(c, c))
        ax, ay = ox + arm["left"] * DPR, oy + (arm["top"] + THICK / 2) * DPR
        img.alpha_composite(layer, (int(ax - c), int(ay - c)))
    scale = 0.7 + 0.3 * p
    out = img.resize((max(1, int(S * scale)), max(1, int(S * scale))), Image.LANCZOS)
    out.putalpha(out.split()[3].point(lambda v: int(v * max(0.0, min(1.0, p)))))
    return out


def frame(t):
    p = pop(t)
    h = int((HALO + 18 + 27 + 8 + 17 + PAD * 2) * DPR)
    card = Image.new("RGB", (int(CARD_W * DPR), h), (255, 255, 255))
    d = ImageDraw.Draw(card)
    for i in range(h):  # Card tone="kitchen" sheen: tint at the top, white by the footer
        k = 1 - (i / h)
        d.line([(0, i), (card.width, i)], fill=tuple(round(255 - (255 - c) * 0.35 * k) for c in WASH))
    d.rounded_rectangle([0, 0, card.width - 1, h - 1], radius=24 * DPR, outline=(232, 236, 230))

    b = badge(p, draw_frac(t))
    cx, cy = card.width / 2, PAD * DPR + (HALO * DPR) / 2
    card.paste(b.convert("RGB"), (int(cx - b.width / 2), int(cy - b.height / 2)), b)

    cop = max(0.0, min(1.0, (p - 0.25) / 0.75))
    if cop > 0:
        y = PAD * DPR + HALO * DPR + 18 * DPR + (1 - cop) * 10 * DPR
        ov = Image.new("RGBA", card.size, (0, 0, 0, 0))
        od = ImageDraw.Draw(ov)
        for s, fnt, col in [("Great!", f_title, (0, 0, 0)),
                            ("Thanks for rating your delivery.", f_sub, (107, 114, 128))]:
            bb = od.textbbox((0, 0), s, font=fnt)
            od.text((card.width / 2 - (bb[2] - bb[0]) / 2, y - bb[1]), s, font=fnt,
                    fill=col + (int(255 * cop),))
            y += fnt.size * 1.28
        card = Image.alpha_composite(card.convert("RGBA"), ov).convert("RGB")
    return card


times = [0.06, 0.25, 0.40, 0.55, 0.75, 1.60]
frames = [frame(t) for t in times]
GAP, LAB, PER_ROW = 16, 26, 3
rows = [frames[i:i + PER_ROW] for i in range(0, len(frames), PER_ROW)]
row_w = [sum(f.width for f in r) + GAP * (len(r) - 1) for r in rows]
row_h = [max(f.height for f in r) for r in rows]
W, H = max(row_w) + 2 * GAP, sum(row_h) + (LAB + GAP) * len(rows) + GAP
sheet = Image.new("RGB", (W, H), (238, 239, 241))
d = ImageDraw.Draw(sheet)
lab = ImageFont.truetype(BOLD, 14)
y = GAP
for ri, r in enumerate(rows):
    x = GAP + (max(row_w) - row_w[ri]) / 2
    for ci, f in enumerate(r):
        sheet.paste(f, (int(x), y))
        d.rectangle([x, y, x + f.width - 1, y + f.height - 1], outline=(205, 206, 210))
        t = times[ri * PER_ROW + ci]
        tag = f"{t*1000:.0f} ms" + ("  → dismiss → home" if t > 1 else "")
        d.text((x + 2, y + f.height + 7), tag, font=lab, fill=(30, 32, 36))
        x += f.width + GAP
    y += row_h[ri] + LAB + GAP
out = "../vibe_images/rating-success-tick.png"
sheet.save(out)
print("wrote", out, sheet.size)
