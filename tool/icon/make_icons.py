"""Generates the Android and iOS launcher icons from ScanDocIcon.jpg.

Run from the project root (needs Pillow and numpy): python tool/icon/make_icons.py
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
SOURCE = Path(__file__).with_name('ScanDocIcon.jpg')
CENTER, HALF, RADIUS = (512, 512), 310, 130  # The blue tile inside the picture.
INSET = 6  # Skip the tile's soft edge.

art = np.asarray(Image.open(SOURCE).convert('RGB'))


def square(half):
    """Art around the tile's centre; outside the tile its edge colours continue."""
    n = np.arange(-half, half)
    x, y = np.meshgrid(n, n)
    core = HALF - RADIUS
    cx, cy = np.clip(x, -core, core), np.clip(y, -core, core)
    dx, dy = x - cx, y - cy
    dist = np.maximum(np.hypot(dx, dy), 1e-6)
    k = np.minimum(1, (RADIUS - INSET) / dist)
    px = np.rint(CENTER[0] + cx + dx * k).astype(int)
    py = np.rint(CENTER[1] + cy + dy * k).astype(int)
    return Image.fromarray(art[py, px])


def resized(image, size):
    return image.resize((size, size), Image.LANCZOS)


tile = square(HALF)

rounded = tile.convert('RGBA')
mask = Image.new('L', (HALF * 8, HALF * 8))
ImageDraw.Draw(mask).rounded_rectangle((0, 0, HALF * 8 - 1, HALF * 8 - 1), RADIUS * 4, fill=255)
rounded.putalpha(mask.resize(rounded.size, Image.LANCZOS))

# Adaptive icons are 108dp, of which the launcher shows the middle 72dp.
adaptive = square(HALF * 108 // 72)

res = ROOT / 'android/app/src/main/res'
for density, scale in {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}.items():
    folder = res / f'mipmap-{density}'
    resized(rounded, int(48 * scale)).save(folder / 'ic_launcher.png')
    resized(adaptive, int(108 * scale)).save(folder / 'ic_launcher_foreground.png')

ios = ROOT / 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
for entry in json.loads((ios / 'Contents.json').read_text())['images']:
    size = round(float(entry['size'].split('x')[0]) * float(entry['scale'].rstrip('x')))
    resized(tile, size).save(ios / entry['filename'])
