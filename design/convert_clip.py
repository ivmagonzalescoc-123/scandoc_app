"""Turns the pictures of home-clip/render.mjs into the clip on ScanDoc's home page.

    node design/home-clip/render.mjs path/to/chrome some/empty/folder
    python design/convert_clip.py some/empty/folder assets/home

With `scan` or `scan_small` behind it, it only makes that file, so both can be made
at the same time.

Needs Python with numpy and Pillow.

What it does, so the clip looks like part of the app and costs the phone little:
- The background is see-through, so the card of the app is behind it.
- Leaves out everything that doesn't change. A scene that stands still is one
  picture, so the phone does nothing while it is shown.
- Starts and ends at the same picture, where the app can rest as long as it likes.

A time in the scene is the same time in the clip. When the scene changes, change the
times of the words in lib/widgets/home_clip.dart too.
"""

import glob
import io
import struct
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np
from PIL import Image

SOURCE = 1920, 1080
FPS = 30


def shrink(path, by):
    """One picture, [by] times smaller. Its colors don't mix with the black of empty pixels."""
    f = np.array(Image.open(path).convert('RGBA').convert('RGBa').reduce(by).convert('RGBA'), np.int16)
    a = f[..., 3]
    a[a < 5] = 0
    a[a > 250] = 255
    f[a < 1] = 0
    return f


def settle(new, shown):
    """Keeps every block of 8 x 8 that only changed by the noise of the video."""
    seen = lambda f: np.concatenate([f[..., :3] * (f[..., 3:] / 255), f[..., 3:]], -1)
    d = np.abs(seen(new) - seen(shown)).max(-1)
    h, w = d.shape
    ph, pw = -h % 8, -w % 8
    blocks = np.pad(d, ((0, ph), (0, pw))).reshape((h + ph) // 8, 8, (w + pw) // 8, 8)
    moved = (blocks.mean((1, 3)) > 0.6) | (blocks.max((1, 3)) > 14)
    moved = moved.repeat(8, 0).repeat(8, 1)[:h, :w]
    return np.where(moved[..., None], new, shown), moved


def picture(f, quality):
    """The chunks of one picture as WebP, for a small one in the shortest way."""
    chunks = encode(f, quality)
    return min(chunks, encode(f, 100, lossless=True), key=len) if f.shape[0] * f.shape[1] < 40000 else chunks


def encode(f, quality, lossless=False):
    out = io.BytesIO()
    Image.fromarray(f).save(
        out, 'WEBP', quality=quality, alpha_quality=80, method=4, lossless=lossless)
    data, chunks, at = out.getvalue(), b'', 12
    while at < len(data):
        kind, size = data[at:at + 4], struct.unpack('<I', data[at + 4:at + 8])[0]
        end = at + 8 + size + (size & 1)
        if kind in (b'ALPH', b'VP8 ', b'VP8L'):
            chunks += data[at:end]
        at = end
    return chunks


class Clip:
    """An animated WebP in which every frame only holds the part that changed."""

    def __init__(self, width, height, workers):
        self.size = width, height
        self.workers = workers
        self.shown = np.zeros((height, width, 4), np.int16)
        self.frames = []  # [milliseconds, x, y, width, height, chunks to come]
        self.ms = 0

    def add(self, f, ms):
        f, moved = settle(f, self.shown)
        self.ms += ms
        if not self.frames:
            moved[:] = True
        elif not moved.any():
            self.frames[-1][0] += ms
            return
        ys, xs = np.where(moved.any(1))[0], np.where(moved.any(0))[0]
        x0, y0, x1, y1 = xs[0] & ~1, ys[0] & ~1, xs[-1] + 1, ys[-1] + 1
        # Nobody sees the finer details of a picture that moves as a whole.
        quality = 56 if moved.mean() > 0.25 and self.frames else 74
        # Not too many at once: each waiting picture takes 2 MB of memory.
        if len(self.frames) > 16:
            self.frames[-16][5].result()
        chunks = self.workers.submit(picture, f[y0:y1, x0:x1].astype(np.uint8), quality)
        self.frames.append([ms, x0, y0, x1 - x0, y1 - y0, chunks])
        self.shown = f

    def save(self, path):
        u24 = lambda n: struct.pack('<I', int(n))[:3]
        chunk = lambda kind, data: kind + struct.pack('<I', len(data)) + data + b'\0' * (len(data) & 1)
        w, h = self.size
        body = chunk(b'VP8X', bytes([0x12, 0, 0, 0]) + u24(w - 1) + u24(h - 1)) + chunk(b'ANIM', bytes(6))
        for ms, x, y, fw, fh, chunks in self.frames:
            place = u24(x // 2) + u24(y // 2) + u24(fw - 1) + u24(fh - 1)
            body += chunk(b'ANMF', place + u24(ms) + b'\2' + chunks.result())
        with open(path, 'wb') as f:
            f.write(b'RIFF' + struct.pack('<I', len(body) + 4) + b'WEBP' + body)
        return len(body) + 12


def convert(source, folder, *names):
    sizes = {name: by for name, by in {'scan': 2, 'scan_small': 3}.items() if name in names or not names}
    with ThreadPoolExecutor(4) as workers:
        clips = {name: Clip(SOURCE[0] // by, SOURCE[1] // by, workers) for name, by in sizes.items()}
        for number, path in enumerate(sorted(glob.glob(f'{source}/*.png'))):
            for name, by in sizes.items():
                f = shrink(path, by)
                clips[name].add(f, round((number + 1) * 1000 / FPS) - round(number * 1000 / FPS))
                if number == 0 and name == 'scan':
                    Image.fromarray(f.astype(np.uint8)).save(
                        f'{folder}/still.webp', quality=88, alpha_quality=90, method=6)
        for name, clip in clips.items():
            size = clip.save(f'{folder}/{name}.webp')
            print('%s: %d pictures, %.2f seconds, %d KB' % (name, len(clip.frames), clip.ms / 1000, size // 1024))


if __name__ == '__main__':
    convert(*sys.argv[1:])
