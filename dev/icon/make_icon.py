#!/usr/bin/env python3
# Regenerate: python3 dev/icon/make_icon.py Resources/AppIcon.png   (needs Pillow + numpy, macOS fonts)
"""Ktav app icon ("Paper"): a book-serif Hebrew kaf (כ, for כתב "Ktav") in black ink on a warm
paper squircle, with a vermilion text caret to its left — where the next letter goes in Hebrew."""
import math, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

S = 4                    # supersampling
N = 1024 * S
OUT = sys.argv[1] if len(sys.argv) > 1 else "AppIcon.png"
PENINIM = "/System/Library/Fonts/Supplemental/NewPeninimMT.ttc"   # face 3: New Peninim MT Bold

PAPER_TOP, PAPER_BOTTOM = "#FFFDF7", "#F1E9D8"
INK = "#1B1F2A"
CARET = "#E8452C"


def P(v):
    return int(round(v * S))


def hex2rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def l_image(a):
    return Image.fromarray(np.asarray(a, np.uint8))


def linear_gradient(c0, c1, angle_deg=90):
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    a = math.radians(angle_deg)
    t = xx * math.cos(a) + yy * math.sin(a)
    t = (t - t.min()) / (t.max() - t.min())
    a0, a1 = np.array(hex2rgb(c0), np.float32), np.array(hex2rgb(c1), np.float32)
    rgb = a0 * (1 - t[..., None]) + a1 * t[..., None]
    img = Image.fromarray(rgb.astype(np.uint8)).convert("RGBA")
    return img


def radial_glow(center, radius, color, opacity):
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    d = np.sqrt((xx - center[0]) ** 2 + (yy - center[1]) ** 2) / radius
    img = Image.new("RGBA", (N, N), color + (0,))
    img.putalpha(l_image(np.clip(1 - d, 0, 1) ** 2 * 255 * opacity))
    return img


def squircle_mask(box, n=5.0):
    """Apple-like continuous-corner squircle."""
    x0, y0, x1, y1 = [P(v) for v in box]
    cx, cy, rx, ry = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    v = np.abs((xx - cx) / rx) ** n + np.abs((yy - cy) / ry) ** n
    return l_image(np.clip((1 - v) * 80 + .5, 0, 1) * 255)


def shadow(mask, blur, dy, opacity, color=(0, 0, 0)):
    sh = Image.new("RGBA", (N, N), color + (0,))
    sh.putalpha(mask.point(lambda v: int(v * opacity)))
    sh = sh.transform(sh.size, Image.AFFINE, (1, 0, 0, 0, 1, -P(dy)))
    return sh.filter(ImageFilter.GaussianBlur(P(blur)))


def clip(img, mask):
    img.putalpha(l_image(np.minimum(np.array(img.getchannel("A")), np.array(mask))))
    return img


def paint(img, mask, color, opacity=1.0):
    layer = Image.new("RGBA", (N, N), color + (255,))
    layer.putalpha(mask.point(lambda v: int(v * opacity)))
    img.alpha_composite(layer)


def letter_and_caret(size, cx, cy, caret_w, gap):
    """The kaf and the caret's box, centered together around (cx, cy), caret on the left."""
    font = ImageFont.truetype(PENINIM, P(size), index=3)
    l, t, r, b = font.getbbox("כ")
    w, h = r - l, b - t
    total = w + P(gap) + P(caret_w)
    left = P(cx) - total / 2
    x, y = left + P(caret_w) + P(gap), P(cy) - h / 2
    mask = Image.new("L", (N, N), 0)
    ImageDraw.Draw(mask).text((x - l, y - t), "כ", font=font, fill=255)
    return mask, (left, y - h * .06, left + P(caret_w), y + h * 1.06)


icon_box = (100, 100, 924, 924)            # macOS icon grid: 824 pt shape in a 1024 canvas
tile = squircle_mask(icon_box)

out = Image.new("RGBA", (N, N), (0, 0, 0, 0))
out.alpha_composite(shadow(tile, 14, 10, .30))
paper = linear_gradient(PAPER_TOP, PAPER_BOTTOM, 90)
paper.putalpha(tile)
out.alpha_composite(paper)
out.alpha_composite(clip(radial_glow((N * .5, N * .2), N * .7, (255, 255, 255), .55), tile))

kaf, caret_box = letter_and_caret(880, 512, 512, 30, 46)
out.alpha_composite(clip(shadow(kaf, 6, 6, .18, (80, 50, 20)), tile))
paint(out, kaf, hex2rgb(INK))
caret = Image.new("L", (N, N), 0)
ImageDraw.Draw(caret).rounded_rectangle(caret_box, radius=P(15), fill=255)
paint(out, caret, hex2rgb(CARET))

# A faint warm rim keeps the light tile from melting into a light Dock.
rim = squircle_mask((101, 101, 923, 923)).filter(ImageFilter.FIND_EDGES)
paint(out, rim, (120, 90, 50), .25)

out = out.resize((1024, 1024), Image.LANCZOS)
out.save(OUT)
print("wrote", OUT)
