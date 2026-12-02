#!/usr/bin/env python3
"""Draws Resources/AppIcon.icns (needs Pillow). Run from the repository root."""
from PIL import Image, ImageDraw, ImageFilter

S, SS = 1024, 2                      # final size, supersampling factor
W = S * SS


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


# Apple icon grid: an 824 px rounded body centred on a 1024 px canvas.
body = 824 * SS
off = (W - body) // 2
rad = int(body * 0.2237)
clear = Image.new("RGBA", (W, W), (0, 0, 0, 0))
canvas = clear.copy()

shadow = clear.copy()
ImageDraw.Draw(shadow).rounded_rectangle(
    [off, off + 12 * SS, off + body, off + body + 12 * SS], rad, fill=(0, 0, 0, 110))
canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(14 * SS)))

column = Image.new("RGBA", (1, W))
for y in range(W):
    t = min(max((y - off) / body, 0), 1)
    column.putpixel((0, y), lerp((36, 40, 70), (13, 14, 24), t) + (255,))
mask = Image.new("L", (W, W), 0)
ImageDraw.Draw(mask).rounded_rectangle([off, off, off + body, off + body], rad, fill=255)
canvas.paste(column.resize((W, W)), (0, 0), mask)

# Mosaic: 4 x 4 tiles, blue -> violet -> teal along the diagonal, fading out
# towards the bottom-right corner.
n = 4
pad = int(body * 0.17)
gap = int(body * 0.03)
tile = (body - 2 * pad - gap * (n - 1)) / n
corner = int(tile * 0.24)
stops = [(97, 158, 255), (189, 133, 255), (69, 209, 189)]


def colour(t):
    t = min(max(t, 0), 1) * (len(stops) - 1)
    i = min(int(t), len(stops) - 2)
    return lerp(stops[i], stops[i + 1], t - i)


alpha = [[1.00, 1.00, 0.92, 0.55],
         [1.00, 0.95, 0.70, 0.34],
         [0.92, 0.70, 0.40, 0.20],
         [0.55, 0.34, 0.20, 0.10]]
glow, tiles = clear.copy(), clear.copy()
gd, td = ImageDraw.Draw(glow), ImageDraw.Draw(tiles)
for r in range(n):
    for c in range(n):
        x0 = off + pad + c * (tile + gap)
        y0 = off + pad + r * (tile + gap)
        rgb, a = colour((r + c) / (2 * (n - 1))), alpha[r][c]
        box = [x0, y0, x0 + tile, y0 + tile]
        gd.rounded_rectangle(box, corner, fill=rgb + (int(90 * a),))
        td.rounded_rectangle(box, corner, fill=rgb + (int(255 * a),))
canvas.alpha_composite(Image.composite(glow.filter(ImageFilter.GaussianBlur(22 * SS)), clear, mask))
canvas.alpha_composite(tiles)

rim = clear.copy()
ImageDraw.Draw(rim).rounded_rectangle(
    [off, off, off + body, off + body], rad, outline=(255, 255, 255, 34), width=2 * SS)
canvas.alpha_composite(rim)

icon = canvas.resize((S, S), Image.LANCZOS)
icon.save("Resources/AppIcon.png")
icon.save("Resources/AppIcon.icns",
          sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)])
print("wrote Resources/AppIcon.icns")
