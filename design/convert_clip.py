"""Turns home-scan.webm into the moving picture on ScanDoc's home page.

    python design/convert_clip.py path/to/ffmpeg design/home-scan.webm assets/home

Needs ffmpeg, and Python with numpy and Pillow. Takes about four minutes.

What it does, so the clip looks like part of the app and costs the phone little:
- Takes out the video's own words. The app writes them, in its own font.
- Fades the lower edge into the card, but only in scenes that are cut off there.
- Leaves out everything that doesn't change. A scene that stands still is one
  picture, so the phone does nothing while it is shown.
- Starts and ends at the same picture, where the app can rest as long as it likes.

The numbers under "This video" belong to this one video. With another one, look at
its frames again, and change the times in lib/widgets/home_clip.dart too.
"""

import io
import struct
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np
from PIL import Image

# ---- This video -------------------------------------------------------------
SOURCE = (1920, 1080)
FPS = 30
REST = 27  # The person is ready, and the zoom hasn't started.
LAST = 287
# Where the video has words, as (first frame, last frame, left, top, right, bottom).
WORDS = [(0, 178, 0.585, 0.30, 1.0, 0.66), (254, LAST, 0.30, 0.745, 0.70, 0.87)]
# Frames to stay at, in milliseconds, so the app's words can be read.
HOLD = {62: 450, 78: 500, 117: 350, LAST: 900}
# The logo fades away while the person comes back.
CROSS_FADE = 10
# Printed with the time they start, for the words in the app.
SCENES = {
    36: 'the zoom starts',
    50: 'the edges',
    78: 'the edges are found',
    80: 'the scan starts',
    118: 'the scan ends',
    122: 'the check mark',
    178: 'before the share panel',
    240: 'the person fades away',
    258: 'the logo stands',
    LAST: 'the logo is held',
}
# -----------------------------------------------------------------------------


def read_frames(ffmpeg, path):
    """Every frame with its transparency. Only this decoder reads that of a WebM."""
    w, h = SOURCE
    cmd = [ffmpeg, '-hide_banner', '-loglevel', 'error', '-c:v', 'libvpx-vp9', '-i', path]
    pipe = subprocess.Popen(cmd + ['-f', 'rawvideo', '-pix_fmt', 'rgba', '-'], stdout=subprocess.PIPE)
    while len(data := pipe.stdout.read(w * h * 4)) == w * h * 4:
        yield np.frombuffer(data, np.uint8).reshape(h, w, 4)


def shrink(frame, by):
    """Makes the picture [by] times smaller, without the black of empty pixels."""
    h, w = frame.shape[0] // by, frame.shape[1] // by
    f = frame.astype(np.float32)
    alpha = f[..., 3:]
    f = np.concatenate([f[..., :3] * alpha, alpha], -1).reshape(h, by, w, by, 4).mean((1, 3))
    return np.concatenate([f[..., :3] / np.maximum(f[..., 3:], 1e-3), f[..., 3:]], -1)


def clean(f, number):
    h, w = f.shape[:2]
    a = f[..., 3]
    for first, last, x0, y0, x1, y1 in WORDS:
        if first <= number <= last:
            a[int(h * y0):int(h * y1), int(w * x0):int(w * x1)] = 0
    a[a < 10] = 0
    a[a > 245] = 255
    # The more the lower edge cuts off, the more it fades.
    cut = min(1.0, float((a[-2:] > 40).mean()) / 0.25)
    if cut:
        t = np.clip((np.arange(h) / h - 0.875) / 0.09, 0, 1)
        a *= (1 - cut * t * t * (3 - 2 * t))[:, None]
    f[a < 1] = 0
    return np.rint(f).clip(0, 255).astype(np.int16)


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
    Image.fromarray(f.astype(np.uint8)).save(
        out, 'WEBP', quality=quality, alpha_quality=60, method=6, lossless=lossless)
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
        quality = 60 if moved.mean() > 0.25 and self.frames else 74
        chunks = self.workers.submit(picture, f[y0:y1, x0:x1], quality)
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


def convert(ffmpeg, source, folder):
    sizes = {'scan': 2, 'scan_small': 3}
    workers = ThreadPoolExecutor(3)
    clips = {name: Clip(SOURCE[0] // by, SOURCE[1] // by, workers) for name, by in sizes.items()}
    first = {name: [] for name in sizes}
    ends = {}
    rounded = lambda n: round((n + 1) * 1000 / FPS) - round(n * 1000 / FPS)
    for number, frame in enumerate(read_frames(ffmpeg, source)):
        for name, by in sizes.items():
            f = clean(shrink(frame, by), number)
            if number <= REST:
                first[name].append(f)
            if number >= REST:
                if name == 'scan' and number in SCENES:
                    print('%6d ms  frame %d, %s' % (clips[name].ms, number, SCENES[number]))
                clips[name].add(f, rounded(number) + HOLD.get(number, 0))
            ends[name] = f
    for name, clip in clips.items():
        for i, f in enumerate(first[name]):
            left = 1 - (i + 1) / CROSS_FADE
            if left > 0:
                logo = ends[name].astype(np.float32)
                logo[..., 3] *= left
                under, over = (Image.fromarray(np.rint(p).astype(np.uint8)) for p in (logo, f))
                f = np.asarray(Image.alpha_composite(under, over)).astype(np.int16)
            if name == 'scan' and i == 0:
                print('%6d ms  the person comes back' % clip.ms)
            clip.add(f, rounded(i))
        size = clip.save(f'{folder}/{name}.webp')
        print('%s: %d frames, %.2f seconds, %d KB' % (name, len(clip.frames), clip.ms / 1000, size // 1024))
    rest = Image.fromarray(first['scan'][REST].astype(np.uint8))
    rest.save(f'{folder}/still.webp', quality=88, alpha_quality=90, method=6)


if __name__ == '__main__':
    convert(*sys.argv[1:4])
