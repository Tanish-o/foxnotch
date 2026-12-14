#!/usr/bin/env python3
"""Builds every FOXNOTCH brand asset from the official logo.

Source of truth: branding/foxnotch-logo-original.webp (the official artwork,
glowing purple logo on pure black; never edited). Run from the repository
root after changing it:

    python3 scripts/make_brand_assets.py

Needs Python 3 with Pillow, NumPy and SciPy (maintainers only; the app has
no dependencies). Writes:
  branding/foxnotch-logo.png   transparent logo with its glow (in-app, promo)
  branding/foxnotch-mark.png   the glossy mark without glow (small sizes)
  branding/foxnotch-app-icon.png  1024 px app icon (README, installer, promo)
  FoxNotch/Resources/Assets.xcassets/LogoGlyph.imageset (FOXNOTCH's menu header)
  FoxNotch/Resources/Assets.xcassets/AppIcon.appiconset   (app icon)
"""
import json, os
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

os.chdir(os.path.join(os.path.dirname(__file__), '..'))
src = np.asarray(Image.open('branding/foxnotch-logo-original.webp').convert('RGB')).astype(np.float64) / 255
m = src.max(axis=2)

# 1. Transparent logo with glow: un-blend from the black background
# (opacity from brightness), so it composites back exactly over black.
alpha = m
rgb = np.clip(np.where(alpha[..., None] > 0, src / np.maximum(alpha[..., None], 1e-6), 0), 0, 1)
ys, xs = np.where(m > 10 / 255)
pad = 24
box = (xs.min() - pad, ys.min() - pad, xs.max() + pad + 1, ys.max() + pad + 1)
logo = Image.fromarray((np.dstack([rgb, alpha]) * 255).round().astype(np.uint8), 'RGBA').crop(box)
logo.save('branding/foxnotch-logo.png')
# 2. Core mark: a filled shape mask, original colours inside it.

T=0.45
base=ndimage.binary_closing(m>T, structure=np.ones((5,5)))
lab,n=ndimage.label(~base)
idx=range(1,n+1)
sizes=ndimage.sum(np.ones_like(m),lab,idx)
means=ndimage.mean(m,lab,idx)
# Fill the ribbon's own gaps (dim violet inside the shape), never the
# notch cut-out or the background (both pure black).
fill=[i for i,sz,mu in zip(idx,sizes,means) if sz<20000 and mu>0.12]
shape=base|np.isin(lab,fill)
soft=ndimage.gaussian_filter(shape.astype(float),0.8)
col=np.where((m>0.2)[...,None], src, rgb)
mark=np.dstack([col,soft])
ys,xs=np.where(soft>0.02); cb=(xs.min(),ys.min(),xs.max()+1,ys.max()+1)
print('mark box',cb,round((cb[2]-cb[0])/(cb[3]-cb[1]),3),'filled',len(fill))
Image.fromarray((mark*255).round().astype(np.uint8),'RGBA').crop(cb).save('branding/foxnotch-mark.png')
mark = Image.open('branding/foxnotch-mark.png')

# 3. Logo glyph: a line drawing of the logo, shipped as a template image so
# macOS tints it to match the text around it (it heads FOXNOTCH's menu).
# Drawn for a 17 pt height, as smooth strokes of
# one weight traced over the artwork (coordinates are pixels of the
# original image): the "f" running into the notch pill, the underside of
# both ribbons, and the fox tail. A pixel trace of the glow art is too
# ragged at 17 pt.
def catmull(points, n=20):
    P = [np.array(p, float) for p in points]
    P = [2 * P[0] - P[1]] + P + [2 * P[-1] - P[-2]]
    out = []
    for i in range(1, len(P) - 2):
        p0, p1, p2, p3 = P[i - 1], P[i], P[i + 1], P[i + 2]
        for t in np.linspace(0, 1, n, endpoint=False):
            out.append(0.5 * (2 * p1 + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                              + (-p0 + 3 * p1 - 3 * p2 + p3) * t ** 3))
    out.append(P[-2])
    return [tuple(p) for p in out]

def bezier(p0, p1, p2, p3, n=24):
    t = np.linspace(0, 1, n)[:, None]
    P = [np.array(p, float) for p in (p0, p1, p2, p3)]
    return [tuple(q) for q in (1 - t) ** 3 * P[0] + 3 * (1 - t) ** 2 * t * P[1] + 3 * (1 - t) * t ** 2 * P[2] + t ** 3 * P[3]]

H = 17                       # pt, glyph height
STROKE = 1.2                 # pt, line weight
top, bot, right = 424, 538, 982          # the pill, measured from the artwork
r = (bot - top) / 2
cx, cy = right - r, (top + bot) / 2
pill = ([(760, top)] + bezier((778, top), (796, top), (792, 466), (812, 466)) + [(884, 466)]
        + bezier((884, 466), (904, 466), (900, top), (918, top)) + [(cx, top)]
        + [(cx + r * np.sin(t), cy - r * np.cos(t)) for t in np.linspace(0, np.pi, 40)] + [(760, bot)])
strokes = [
    # The "f": stem and top edge, the notch pill, then the crossbar's top edge.
    catmull([(300, 770), (336, 700), (362, 620), (398, 540), (446, 476), (510, 436), (590, 416),
             (670, 413), (735, 419), (760, top)])[:-1] + pill
    + catmull([(760, bot), (700, 543), (620, 549), (540, 553), (470, 551)])[1:],
    catmull([(722, 436), (660, 466), (580, 494), (500, 505), (450, 518), (412, 545), (385, 590)]),  # top ribbon
    catmull([(742, 549), (700, 571), (650, 606), (590, 632), (520, 646), (460, 654), (418, 672), (392, 705)]),  # crossbar
    catmull([(392, 705), (414, 765), (398, 815), (352, 852), (290, 874), (222, 902)]),   # tail
    catmull([(222, 902), (226, 850), (250, 805), (290, 770), (318, 748)]),
    catmull([(262, 858), (310, 832), (352, 800), (372, 770)]),
]
K = 4                                    # supersampling
w = STROKE * 493 / H                     # the logo is 493 px tall in the artwork
canvas = Image.new('L', (src.shape[1] * K, src.shape[0] * K), 0)
draw = ImageDraw.Draw(canvas)
for line in strokes:
    draw.line([(x * K, y * K) for x, y in line], fill=255, width=round(w * K), joint='curve')
    for x, y in (line[0], line[-1]):     # round caps
        draw.ellipse([(x - w / 2) * K, (y - w / 2) * K, (x + w / 2) * K, (y + w / 2) * K], fill=255)
glyph = canvas.resize((src.shape[1], src.shape[0]), Image.LANCZOS)
glyph = glyph.crop(glyph.getbbox())
W = round(H * glyph.width / glyph.height)  # logo proportions kept
out = 'FoxNotch/Resources/Assets.xcassets/LogoGlyph.imageset'
os.makedirs(out, exist_ok=True)
for f in os.listdir(out):
    os.remove(os.path.join(out, f))
files = []
for s in (1, 2):                         # macOS uses 1x and 2x
    pad = s                              # 1 pt margin, centred
    g = glyph.resize((W * s, H * s), Image.LANCZOS)
    img = Image.new('RGBA', (W * s + 2 * pad, H * s + 2 * pad), (0, 0, 0, 0))
    img.paste(Image.new('RGBA', g.size, (0, 0, 0, 255)), (pad, pad), g)
    name = f'logo-glyph@{s}x.png'
    img.save(f'{out}/{name}')
    files.append({"idiom": "universal", "scale": f"{s}x", "filename": name})
json.dump({"images": files, "info": {"author": "xcode", "version": 1},
           "properties": {"template-rendering-intent": "template"}}, open(f'{out}/Contents.json', 'w'), indent=2)
print('logo glyph', W + 2, 'x', H + 2, 'pt')

# 4. App icon: the glowing logo on a black macOS tile (824 of 1024, the
# system icon grid) with a soft purple ambient light. Proportions kept.
def tile_icon(size, use_mark):
    S = 1024
    yy, xx = np.mgrid[0:S, 0:S].astype(float)
    x0, y0, side, r = 100, 100, 824, 185
    # Rounded-square mask, antialiased.
    dx = np.maximum(np.maximum(x0 + r - xx, xx - (x0 + side - r)), 0)
    dy = np.maximum(np.maximum(y0 + r - yy, yy - (y0 + side - r)), 0)
    inside = np.clip(r - np.hypot(dx, dy) + 0.5, 0, 1)
    # Background: deep black with a faint violet light behind the logo.
    glow = np.exp(-(((xx - 512) / 360) ** 2 + ((yy - 520) / 300) ** 2))
    bg = np.dstack([0.012 + 0.10 * glow, 0.008 + 0.02 * glow, 0.02 + 0.20 * glow])
    tile = np.dstack([bg, inside])
    # Drop shadow under the tile, like system icons.
    shadow = ndimage.gaussian_filter(np.roll(inside, 12, axis=0), 14) * 0.45
    canvas = np.zeros((S, S, 4)); canvas[..., 3] = shadow
    img = Image.fromarray((canvas * 255).round().astype(np.uint8), 'RGBA')
    img.alpha_composite(Image.fromarray((tile * 255).round().astype(np.uint8), 'RGBA'))
    art = mark if use_mark else logo
    w = 700 if not use_mark else 640
    h = round(w * art.height / art.width)
    art = art.resize((w, h), Image.LANCZOS)
    img.alpha_composite(art, ((S - w) // 2, (S - h) // 2 + 6))
    return img.resize((size, size), Image.LANCZOS)

iconset = 'FoxNotch/Resources/Assets.xcassets/AppIcon.appiconset'
for px in (16, 32, 64, 128, 256, 512, 1024):
    tile_icon(px, use_mark=px <= 32).save(f'{iconset}/icon_{px}.png')
tile_icon(1024, use_mark=False).save('branding/foxnotch-app-icon.png')

print('Brand assets written.')
