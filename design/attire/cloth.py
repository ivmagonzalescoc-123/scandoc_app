"""Draws cloth: pieces with their own height, so folds, seams and edges catch light.

Everything is measured in heads: 1 is from the top of the head to the chin, x is 0 in the
middle, and y is 0 at the chin and goes down.
"""
import os

import cv2
import numpy as np

HEAD = 520  # Pixels per head in the finished picture.
WIDE, HIGH, TOP = 2.7, 1.75, 0.05  # Heads. TOP is above the chin.
SS = int(os.environ.get('SMOOTH', 2))  # 1 is a quick draft.
S = HEAD * SS
W, H = round(WIDE * S), round((HIGH + TOP) * S)
Y, X = np.mgrid[0:H, 0:W].astype(np.float32)
X, Y = (X - W / 2) / S, Y / S - TOP

LIGHT = np.array([-0.42, -0.55, 0.95], np.float32)
LIGHT /= np.linalg.norm(LIGHT)


def blur(a, heads):
    return cv2.GaussianBlur(a, (0, 0), max(0.3, heads * S))


def path(*parts):
    """Points of an outline: (x, y) for a corner, or a longer tuple for a curve to its last point."""
    out = []
    for p in parts:
        if len(p) == 2:
            out.append(p)
            continue
        pts = [out[-1]] + [p[i:i + 2] for i in range(0, len(p), 2)]
        for t in np.linspace(0, 1, 40)[1:]:
            q = [np.array(a, float) for a in pts]
            while len(q) > 1:
                q = [a + (b - a) * t for a, b in zip(q, q[1:])]
            out.append(tuple(q[0]))
    return np.array(out)


def mirror(points):
    return points * [-1, 1]


def mask(points):
    m = np.zeros((H, W), np.uint8)
    p = np.round(np.stack([points[:, 0] * S + W / 2, (points[:, 1] + TOP) * S], 1) * 16).astype(np.int32)
    cv2.fillPoly(m, [p], 255, cv2.LINE_AA, 4)
    return m.astype(np.float32) / 255


def line(points, width):
    m = np.zeros((H, W), np.uint8)
    p = np.round(np.stack([points[:, 0] * S + W / 2, (points[:, 1] + TOP) * S], 1) * 16).astype(np.int32)
    cv2.polylines(m, [p], False, 255, max(1, round(width * S)), cv2.LINE_AA, 4)
    return m.astype(np.float32) / 255


def noise(scale_x, scale_y=None, seed=0):
    r = np.random.default_rng(seed)
    n = cv2.GaussianBlur(r.standard_normal((H, W)).astype(np.float32), (0, 0), max(0.4, scale_x * S), sigmaY=max(0.4, (scale_y or scale_x) * S))
    return n / n.std()


def fold(x1, y1, x2, y2, width, high):
    """A ridge (or a valley, below 0) from one point to another, fading at its ends."""
    dx, dy = x2 - x1, y2 - y1
    long = np.hypot(dx, dy)
    along = ((X - x1) * dx + (Y - y1) * dy) / long ** 2
    across = ((X - x1) * dy - (Y - y1) * dx) / long
    grow = 0.55 + 0.9 * np.clip(along, 0, 1)
    ends = np.clip(along / 0.25, 0, 1) * np.clip((1 - along) / 0.35, 0, 1)
    ends = ends * ends * (3 - 2 * ends)
    return high * ends * np.exp(-(across / (width * grow)) ** 2)


def twill(step, angle=0.9):
    t = (X * np.cos(angle) + Y * np.sin(angle)) / step * 2 * np.pi
    return np.sin(t)


class Picture:
    def __init__(self):
        self.rgb = np.zeros((H, W, 3), np.float32)
        self.alpha = np.zeros((H, W), np.float32)

    def shadow(self, m, dx=0.0, dy=0.012, soft=0.02, dark=0.45, only=True):
        """What a piece takes away of the light on the pieces below it."""
        move = np.float32([[1, 0, dx * S], [0, 1, dy * S]])
        s = blur(cv2.warpAffine(m, move, (W, H)), soft) * dark
        self.rgb *= (1 - s)[..., None]
        if not only:
            self.alpha = np.maximum(self.alpha, s * (1 - self.alpha) + self.alpha)

    def piece(self, m, color, height, edge=0.012, round_=0.010, weave=0.0, shine=0.0, tight=30.0, depth=1.0, shade=None):
        """Lays a piece of cloth on top, lit from the upper left."""
        inside = cv2.distanceTransform((m > 0.5).astype(np.uint8), cv2.DIST_L2, 5) / S
        z = height + round_ * (1 - np.exp(-inside / edge))
        z = blur(z.astype(np.float32), 0.0012)
        gy, gx = np.gradient(z * S)
        n = np.stack([-gx * depth, -gy * depth, np.ones_like(gx)], -1)
        n /= np.linalg.norm(n, axis=-1, keepdims=True)
        lit = np.clip(n @ LIGHT, 0, 1)
        half = LIGHT + np.array([0, 0, 1], np.float32)
        half /= np.linalg.norm(half)
        gloss = np.clip(n @ half, 0, 1) ** tight * shine
        tone = 0.34 + 0.86 * lit
        if shade is not None:
            tone = tone * shade
        c = np.asarray(color, np.float32)
        if c.ndim == 1:
            c = np.broadcast_to(c / 255, (H, W, 3))
        c = c * (tone * (1 + weave))[..., None] if np.ndim(weave) else c * tone[..., None]
        c = c + gloss[..., None]
        a = m[..., None]
        self.rgb = self.rgb * (1 - a) + c * a
        self.alpha = self.alpha + m * (1 - self.alpha)

    def stitch(self, points, color=0.75, width=0.003, strength=0.5):
        s = line(points, width) * strength
        self.rgb *= (1 - s * (1 - color))[..., None]

    def save(self, name, quality=88):
        """Straight colors, scaled down, as WebP with transparency."""
        a = np.clip(self.alpha, 0, 1)
        rgb = np.clip(self.rgb, 0, 1) * a[..., None]
        size = (W // SS, H // SS)
        a = cv2.resize(a, size, interpolation=cv2.INTER_AREA)
        rgb = cv2.resize(rgb, size, interpolation=cv2.INTER_AREA) / np.maximum(a, 1e-4)[..., None]
        out = np.dstack([np.clip(rgb, 0, 1), a])
        from PIL import Image
        img = Image.fromarray((out * 255 + 0.5).astype(np.uint8), 'RGBA')
        img.save(name, quality=quality, method=6, alpha_quality=95)
        return img
