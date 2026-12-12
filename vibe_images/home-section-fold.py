import json
from PIL import Image, ImageDraw, ImageFont

DPR = 2
PHONE_W, FOLD, GAP, MARGIN = 375, 620, 28, 20
BOLD = "C:/Windows/Fonts/arialbd.ttf"
REG = "C:/Windows/Fonts/arial.ttf"
NODE = "C:/Users/Me/Documents/GitHub/kapuka_food/customer/node_modules/@expo/vector-icons/build/vendor/react-native-vector-icons/"
ICONS = NODE + "Fonts/Ionicons.ttf"
GLYPHS = json.load(open(NODE + "glyphmaps/Ionicons.json"))

BLACK, WHITE, GOLD = (0, 0, 0), (255, 255, 255), (251, 191, 36)
GRAY, BRONZE = (107, 114, 128), (43, 29, 5)
INK = {"kitchen": (58, 119, 23), "rider": (234, 88, 12), "money": (202, 138, 4), "ink": (0, 0, 0)}
STRENGTH = {"kitchen": .10, "rider": .10, "money": .20, "ink": 1.0}
HEAD_ICON = {"Featured Meals": "restaurant", "Categories": "grid", "Top Rated": "star",
             "Newest on the menu": "flame"}


def wash(tone):
    if tone == "ink":
        return (244, 245, 247)
    k = STRENGTH[tone]
    return tuple(round(255 - k * (255 - c)) for c in INK[tone])


def font(size, bold=True):
    return ImageFont.truetype(BOLD if bold else REG, int(size * DPR))


def ifont(size):
    return ImageFont.truetype(ICONS, int(size * DPR))


# Everything below is laid out in dp; the primitives scale to the bitmap.
def box(d, x0, y0, x1, y1, r, fill=None, outline=None):
    d.rounded_rectangle([x0 * DPR, y0 * DPR, x1 * DPR, y1 * DPR], radius=r * DPR,
                        fill=fill, outline=outline, width=DPR)


def disc(d, x, y, size, fill):
    d.ellipse([x * DPR, y * DPR, (x + size) * DPR, (y + size) * DPR], fill=fill)


def txt(d, x, y, s, fnt, fill):
    d.text((x * DPR, y * DPR), s, font=fnt, fill=fill)
    return d.textlength(s, font=fnt) / DPR


def measure(s, fnt):
    return fnt.getlength(s) / DPR


def ico(d, x, y, name, size, fill):
    d.text((x * DPR, y * DPR), chr(GLYPHS[name]), font=ifont(size), fill=fill)


def header(d, y):
    y += 24  # status bar / safe area
    box(d, MARGIN, y, MARGIN + 32, y + 32, 10, fill=BLACK)
    ico(d, MARGIN + 8, y + 7, "grid", 17, WHITE)
    txt(d, MARGIN + 41, y + 4, "Kapuka Food", font(20), BLACK)
    for i, (name, col) in enumerate([("cart-outline", INK["money"]), ("notifications-outline", (109, 40, 217))]):
        bx = PHONE_W - MARGIN - 38 - i * 50
        box(d, bx, y, bx + 38, y + 38, 19, fill=WHITE, outline=(240, 240, 240))
        ico(d, bx + 8, y + 8, name, 22, col)
    y += 40
    box(d, MARGIN, y, MARGIN + 172, y + 29, 20, fill=WHITE, outline=(240, 240, 240))
    ico(d, MARGIN + 10, y + 7, "location-outline", 16, INK["rider"])
    txt(d, MARGIN + 30, y + 7, "123 Rivonia Rd", font(13, False), GRAY)
    return y + 29 + 12


def search(d, y):
    y += 12
    box(d, MARGIN, y, PHONE_W - MARGIN, y + 48, 14, fill=WHITE, outline=(226, 228, 231))
    ico(d, MARGIN + 14, y + 15, "search", 18, GRAY)
    txt(d, MARGIN + 40, y + 16, "Search dishes", font(13, False), (156, 163, 175))
    return y + 48 + 4


def strip(d, y):
    y += 10
    x = MARGIN
    for label, tone in [("Featured", "kitchen"), ("Categories", "rider"), ("Top Rated", "money")]:
        w = 34 + measure(label, font(12))
        box(d, x, y, x + w, y + 32, 16, fill=WHITE, outline=(240, 240, 240))
        disc(d, x + 11, y + 13, 6, INK[tone])
        txt(d, x + 23, y + 8, label, font(12), BLACK)
        x += w + 8
    return y + 32


def anchors(d, y, title, tone, action=None):
    disc(d, MARGIN, y, 22, wash(tone))
    ico(d, MARGIN + 5, y + 4, HEAD_ICON[title], 13, INK[tone])
    txt(d, MARGIN + 30, y - 1, title, font(18), BLACK)
    if action:
        w = 27 + measure(action, font(13))
        bx = PHONE_W - MARGIN - w
        box(d, bx, y - 2, bx + w, y + 24, 15, fill=wash(tone))
        txt(d, bx + 10, y + 3, action, font(13), BLACK)
        ico(d, bx + w - 15, y + 3, "chevron-forward", 13, INK[tone])
    return y + 22 + 12


def plain_head(d, y, title):
    txt(d, MARGIN, y - 1, title, font(18), BLACK)
    link = {"Newest on the menu": None, "Categories": "All"}.get(title, "See All")
    if link:
        w = measure(link, font(13, False))
        txt(d, PHONE_W - MARGIN - w, y + 4, link, font(13, False), BLACK)
    return y + 22 + 10


def hero(d, y):
    box(d, MARGIN, y, PHONE_W - MARGIN, y + 210, 16, fill=BRONZE)
    tx, ty = MARGIN + 16, y + 16
    box(d, tx, ty, tx + 62, ty + 20, 8, fill=GOLD)
    txt(d, tx + 8, ty + 3, "Mains", font(11), BLACK)
    txt(d, tx, ty + 28, "Fillet Mignon", font(18), WHITE)
    txt(d, tx, ty + 60, "Grilled sirloin, rosemary butter", font(11, False), (215, 215, 215))
    txt(d, tx, ty + 86, "R320", font(22), GOLD)
    box(d, tx, ty + 122, tx + 104, ty + 153, 16, fill=GOLD)
    txt(d, tx + 14, ty + 130, "Order Now", font(13), BLACK)
    disc(d, PHONE_W - MARGIN - 168, y + 22, 140, (74, 50, 8))
    return y + 210


def cards(d, y, panel=True):
    x = MARGIN
    box(d, x, y / 1, x + 220, y + 302, 16, fill=WHITE, outline=(235, 236, 238))
    if panel:
        box(d, x + 8, y + 8, x + 212, y + 192, 12, fill=wash("money"))
    disc(d, x + 60, y + 45, 100, (198, 138, 4))
    txt(d, x + 12, y + 205, "Fillet Mignon", font(14), BLACK)
    txt(d, x + 12, y + 228, "Mains", font(11, False), GRAY)
    txt(d, x + 12, y + 258, "R320", font(16), (207, 19, 34))
    box(d, x + 145, y + 256, x + 208, y + 286, 15, fill=BLACK)
    txt(d, x + 158, y + 263, "Order", font(12), WHITE)
    return y + 302


def chips(d, y):
    x = MARGIN
    for label in ["Mains", "Snacks", "Drinks", "Desserts"]:
        w = 32 + measure(label, font(13, False))
        box(d, x, y, x + w, y + 34, 20, fill=wash("money"))
        ico(d, x + 12, y + 9, "fast-food-outline", 16, BLACK)
        txt(d, x + 32, y + 9, label, font(13, False), BLACK)
        x += w + 12
    return y + 34


def panel(after):
    img = Image.new("RGB", (int(PHONE_W * DPR), int((FOLD + 8) * DPR)), WHITE)
    d = ImageDraw.Draw(img)
    y = search(d, header(d, 0))
    if after:
        y = strip(d, y)
        y = anchors(d, y + 28, "Featured Meals", "kitchen", "See All")
        y = cards(d, y)
        y = anchors(d, y + 28, "Newest on the menu", "ink")
        y = hero(d, y)
    else:
        y = plain_head(d, y + 12, "Newest on the menu")
        y = hero(d, y)
        y = plain_head(d, y + 28, "Featured Meals")
        y = cards(d, y)
        y = plain_head(d, y + 28, "Categories")
        y = chips(d, y)
    d.line([0, FOLD * DPR, img.width, FOLD * DPR], fill=(224, 55, 84), width=2)
    return img


def caption(img, text):
    bar = Image.new("RGB", (img.width, 34 * 2), (238, 239, 241))
    ImageDraw.Draw(bar).text((10, 10), text, font=font(13), fill=(30, 32, 36))
    return bar


a, b = panel(False), panel(True)
sheet = Image.new("RGB", (a.width + b.width + GAP * DPR, a.height + 34 * 5), (238, 239, 241))
sheet.paste(caption(a, "BEFORE  -  specials first, flat headers"), (0, 0))
sheet.paste(caption(b, "AFTER  -  jump strip, Featured first, tone anchors"), (a.width + GAP * DPR, 0))
sheet.paste(a, (0, 34 * 2))
sheet.paste(b, (a.width + GAP * DPR, 34 * 2))
ImageDraw.Draw(sheet).text((20, a.height + 34 * 3), "red line = 620dp of usable height (iPhone SE class)",
                           font=font(12), fill=(30, 32, 36))
out = "../vibe_images/home-section-fold.png"
sheet.save(out)
print("wrote", out, sheet.size)
