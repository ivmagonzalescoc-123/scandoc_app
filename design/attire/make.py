"""Makes the attire for ID photos: python make.py <folder> [names]"""
import sys

import cv2
import numpy as np

from cloth import *

both = lambda p: (p, mirror(p))


def torso(shoulder=1.0):
    """The shape of the body under the cloth."""
    x = X / (1.18 * shoulder)
    chest = 0.42 * np.sqrt(np.clip(1.02 - np.clip(np.abs(x), 0, 1) ** 2.6, 0, None))
    return (chest - 0.10 * np.exp(-((Y - 0.25) / 0.22) ** 2)).astype(np.float32)


def wool(seed, amount=0.05):
    return amount * (0.45 * twill(0.0062) + 0.55 * noise(0.0011, 0.0011, seed)) + 0.018 * noise(0.03, 0.05, seed + 1)


def cotton(seed, amount=0.012):
    return amount * noise(0.0012, 0.0012, seed) + 0.006 * noise(0.03, 0.03, seed + 1)


# ---------------------------------------------------------------- Shirt and tie

# White that still shows light and shade on a white background.
WHITE, COLLAR = (221, 225, 233), (231, 234, 241)


def shirt(p, color=WHITE, sheer=None, under=False):
    """[under] a jacket only the middle is seen."""
    body = path((-0.36, 0.26), (-0.60, 0.42), (-0.60, 1.8), (0.60, 1.8), (0.60, 0.42), (0.36, 0.26), (0.20, 0.42), (-0.20, 0.42)) if under else path((-0.36, 0.24), (-0.60, 0.33, -0.95, 0.40, -1.07, 0.56), (-1.20, 0.75, -1.24, 1.2, -1.27, 1.8), (1.27, 1.8), (1.24, 1.2, 1.20, 0.75, 1.07, 0.56), (0.95, 0.40, 0.60, 0.33, 0.36, 0.24), (0.20, 0.42), (-0.20, 0.42))
    folds = sum(fold(*f) for f in [
        (-0.42, 0.42, -0.58, 1.30, 0.045, 0.016), (0.40, 0.44, 0.60, 1.25, 0.05, 0.015), (-0.94, 0.95, -0.55, 1.42, 0.060, 0.017),
        (0.94, 0.98, 0.52, 1.48, 0.065, 0.015), (-0.92, 0.76, -0.62, 1.05, 0.050, 0.009), (0.92, 0.80, 0.60, 1.12, 0.055, 0.008),
        (-1.02, 0.70, -1.12, 1.55, 0.05, 0.022), (1.02, 0.72, 1.12, 1.5, 0.05, 0.022), (-0.24, 0.9, -0.34, 1.7, 0.05, 0.010), (0.25, 0.95, 0.36, 1.7, 0.05, 0.010)])
    p.piece(mask(body), color, torso() + folds, weave=cotton(3) if sheer is None else sheer, depth=0.75)
    # Where the sleeves are sewn on.
    for side in () if under else both(path((-0.98, 0.45), (-0.99, 0.75, -0.95, 1.0, -0.86, 1.32))):
        p.stitch(side, 0.55, 0.004, 0.5)
        p.stitch(side + [0.012 * np.sign(side[0, 0]) * -1, 0], 1.2, 0.004, 0.25)


def placket(p, color, buttons=(0.62, 0.95, 1.28, 1.6), width=0.075, button=(236, 236, 238), low=1.8):
    strip = path((-width, 0.40), (0, 0.375), (width, 0.40), (width, low), (-width, low))
    p.shadow(mask(strip), 0.006, 0.0, 0.008, 0.18)
    p.piece(mask(strip), color, torso(), weave=cotton(9), depth=0.75, round_=0.004, edge=0.006)
    for x in (-width + 0.014, width - 0.014):
        p.stitch(path((x, 0.40), (x, low)), 0.6, 0.002, 0.35)
    for y in buttons:
        dot(p, 0, y, 0.021, button)


def dot(p, x, y, r, color, holes=True):
    a = np.linspace(0, 2 * np.pi, 60)
    ring = np.stack([x + r * np.cos(a), y + r * np.sin(a)], 1)
    p.shadow(mask(ring), 0.004, 0.006, 0.006, 0.45)
    dish = -0.35 * np.clip(1 - np.hypot(X - x, Y - y) / (r * 0.7), 0, 1) * r
    p.piece(mask(ring), color, dish, edge=0.005, round_=0.006, shine=0.25, tight=40)
    if holes:
        for dx in (-1, 1):
            for dy in (-1, 1):
                hole = ring * 0 + [x + dx * r * 0.22, y + dy * r * 0.22] + (ring - [x, y]) * 0.13
                p.rgb *= (1 - 0.65 * mask(hole))[..., None]


def leaves(p, color=COLLAR, tip=(-0.245, 0.665), weave=None, gap=0.012, stand=True):
    """The two halves of a shirt collar, folded down."""
    for sign in (1, -1):
        flip = lambda q: q if sign == 1 else mirror(q)
        leaf = flip(path((-0.288, 0.09), (-0.285, 0.22, -0.17, 0.335, -gap, 0.385), tip, (-0.33, 0.52, -0.37, 0.38, -0.375, 0.27), (-0.36, 0.17, -0.33, 0.11, -0.288, 0.09)))
        p.shadow(mask(leaf), 0.004, 0.016, 0.018, 0.42)
        roll = 0.05 * np.exp(-((np.abs(X) - 0.30) / 0.07) ** 2)
        p.piece(mask(leaf), color, roll, weave=cotton(5) if weave is None else weave, edge=0.020, round_=0.016, depth=0.8)
        inner = flip(path((-gap - 0.022, 0.415), (tip[0] + 0.004, tip[1] - 0.028), (-0.318, 0.51, -0.352, 0.38, -0.357, 0.28)))
        p.stitch(inner, 0.55, 0.0022, 0.45)


def back(p, color, dark=0.62):
    """The inside of a collar, behind the neck."""
    inside = path((-0.30, 0.12), (-0.20, 0.03, 0.20, 0.03, 0.30, 0.12), (0.26, 0.30, 0.10, 0.40, 0, 0.41), (-0.10, 0.40, -0.26, 0.30, -0.30, 0.12))
    p.piece(mask(inside), color, np.zeros((H, W), np.float32), shade=dark - 0.25 * np.clip((Y - 0.05) / 0.3, 0, 1), weave=cotton(6))


def tie(p, color, pattern=None, seed=20):
    base = np.broadcast_to(np.float32(color) / 255, (H, W, 3)).copy()
    if pattern == 'stripe':
        t = ((X * 0.75 + Y) % 0.115) / 0.115
        band = np.clip(1 - np.abs(t - 0.5) / 0.055, 0, 1) ** 0.5
        base += band[..., None] * (np.float32([196, 202, 214]) / 255 - base) * 0.75
    elif pattern == 'dot':
        u, v = (X + Y) / 0.062, (X - Y) / 0.062
        d = np.hypot(u - np.round(u), v - np.round(v))
        base += np.clip((0.15 - d) / 0.05, 0, 1)[..., None] * (np.float32([205, 212, 226]) / 255 - base) * 0.8
    weave = 0.10 * twill(0.0085, 2.3) + 0.03 * noise(0.002, 0.002, seed)
    blade = path((-0.052, 0.545), (-0.075, 0.75, -0.115, 1.2, -0.15, 1.8), (0.15, 1.8), (0.115, 1.2, 0.075, 0.75, 0.052, 0.545))
    dimple = fold(0.0, 0.52, 0.01, 0.92, 0.020, -0.028) + fold(-0.035, 0.53, -0.055, 0.85, 0.016, 0.012) + fold(0.035, 0.53, 0.06, 0.85, 0.016, 0.012)
    p.shadow(mask(blade), 0.010, 0.006, 0.020, 0.40)
    p.piece(mask(blade), base, 0.10 * np.sqrt(np.clip(1.05 - (X / 0.17) ** 2, 0, None)) + dimple, weave=weave, shine=0.10, tight=14, edge=0.010, round_=0.010)
    # The stripes of the knot go the other way.
    if pattern == 'stripe':
        base = np.broadcast_to(np.float32(color) / 255, (H, W, 3)).copy()
        t = ((-X * 0.9 + Y * 0.8) % 0.115) / 0.115
        base += (np.clip(1 - np.abs(t - 0.62) / 0.055, 0, 1) ** 0.5)[..., None] * (np.float32([196, 202, 214]) / 255 - base) * 0.75
    knot = path((-0.092, 0.385), (-0.03, 0.365, 0.03, 0.365, 0.092, 0.385), (0.088, 0.46, 0.07, 0.53, 0.058, 0.575), (0.02, 0.59, -0.02, 0.59, -0.058, 0.575), (-0.07, 0.53, -0.088, 0.46, -0.092, 0.385))
    p.shadow(mask(knot), 0.004, 0.016, 0.014, 0.5)
    p.piece(mask(knot), base, 0.09 * np.sqrt(np.clip(1.1 - (X / 0.11) ** 2, 0, None)) + fold(-0.05, 0.40, 0.02, 0.57, 0.02, 0.008), weave=weave, shine=0.12, tight=14, edge=0.016, round_=0.018)


# --------------------------------------------------------------------- Jackets

def jacket(p, color, seed=30, wide=1.0, low=1.9, peak=False, slim=0.0, amount=0.05, pocket=True, button=None):
    w, k = wide, wool(seed, amount)
    z = torso(wide)
    drape = sum(fold(*f) for f in [
        (-0.80 * w, 0.62, -0.62, 1.55, 0.075, 0.016), (0.80 * w, 0.62, 0.62, 1.55, 0.075, 0.016),
        (-0.97 * w, 0.95, -0.72, 1.6, 0.035, 0.020), (0.97 * w, 0.95, 0.72, 1.6, 0.035, 0.020),
        (-0.95 * w, 0.58, -1.00 * w, 0.90, 0.045, -0.012), (0.95 * w, 0.58, 1.00 * w, 0.90, 0.045, -0.012)])
    for sign in (1, -1):
        flip = lambda q: q if sign == 1 else mirror(q)
        arm = flip(path((-0.90 * w, 0.42), (-1.02 * w, 0.43, -1.13 * w, 0.52, -1.17 * w, 0.72), (-1.22 * w, 1.0, -1.25 * w, 1.4, -1.27 * w, 1.8), (-0.80 * w, 1.8), (-0.82 * w, 1.2)))
        sleeve = 0.30 * np.sqrt(np.clip(1.03 - ((np.abs(X) - 1.02 * w) / 0.27) ** 2, 0, None)) + sum(fold(*f) for f in [
            (-1.05 * w, 0.62, -1.12 * w, 1.6, 0.05, 0.022), (1.05 * w, 0.62, 1.12 * w, 1.6, 0.05, 0.022),
            (-1.18 * w, 1.0, -0.95 * w, 1.35, 0.035, 0.014), (1.18 * w, 1.05, 0.95 * w, 1.4, 0.035, 0.014)])
        p.piece(mask(arm), color, sleeve, weave=k, depth=0.8)
    for sign in (1, -1):  # The left side closes over the right.
        flip = lambda q: q if sign == 1 else mirror(q)
        front = flip(path((-0.335, 0.22), (-0.60, 0.335, -0.86 * w, 0.385, -1.00 * w, 0.455), (-1.05 * w, 0.60, -1.00 * w, 0.95, -0.885 * w, 1.30), (-0.90 * w, 1.8), (0.10, 1.95), (0.02, low), (-0.15, 1.1, -0.30, 0.6, -0.335, 0.22)))
        p.shadow(mask(front), 0.0, 0.010, 0.022, 0.40)
        p.piece(mask(front), color, z + drape, weave=k, edge=0.014, round_=0.012, depth=0.8)
        if pocket and sign == -1:
            welt = path((0.47, 1.16), (0.75, 1.125), (0.755, 1.185), (0.475, 1.222))
            p.shadow(mask(welt), 0.0, 0.008, 0.008, 0.35)
            p.piece(mask(welt), color, z, weave=k, edge=0.006, round_=0.007, depth=0.8)
    for sign in (1, -1):
        flip = lambda q: q if sign == 1 else mirror(q)
        s = slim
        point = (-0.70 + s, 0.655) if peak else (-0.655 + s, 0.745)
        notch = (-0.515 + s, 0.735)
        lapel = flip(path((-0.262, 0.60), notch, point, (-0.60 + s, 1.05, -0.36 + s * 0.6, 1.45, 0.02, low), (-0.13, 1.25, -0.20, 0.9, -0.262, 0.60)))
        roll = 0.045 * np.exp(-((np.abs(X) - np.clip(0.335 - (Y - 0.24) * 0.19, 0, 1)) / 0.055) ** 2)
        p.shadow(mask(lapel), 0.0, 0.020, 0.026, 0.55)
        p.piece(mask(lapel), color, roll + 0.10 * z, weave=k, edge=0.012, round_=0.013)
        p.stitch(flip(path((point[0] + 0.02, point[1] + 0.012), (-0.575 + s, 1.04, -0.335 + s * 0.6, 1.44, 0.03, low))), 0.5, 0.0022, 0.35)
        collar = flip(path((-0.318, 0.155), (-0.335, 0.33, -0.30, 0.50, -0.250, 0.655), (-0.50 + s, 0.700), (-0.545 + s, 0.605), (-0.485, 0.47, -0.425, 0.33, -0.398, 0.235), (-0.380, 0.175, -0.35, 0.150, -0.318, 0.155)))
        p.shadow(mask(collar), 0.0, 0.016, 0.018, 0.5)
        around = 0.07 * np.exp(-((np.abs(X) - 0.375) / 0.075) ** 2)
        p.piece(mask(collar), color, around, weave=k, edge=0.012, round_=0.013)
        p.stitch(flip(path((-0.262, 0.655), (-0.505 + s, 0.700))), 0.2, 0.004, 0.6)
    if button:
        dot(p, 0.03, low - 0.02, 0.034, button)


def blouse(p, color=(226, 226, 230), neck='round'):
    """What is worn below a blazer: smooth cloth with a round or a small V neck."""
    if neck == 'round':
        edge = [(-0.335, 0.20), (-0.30, 0.44, -0.16, 0.52, 0.0, 0.52), (0.16, 0.52, 0.30, 0.44, 0.335, 0.20)]
    else:
        edge = [(-0.335, 0.20), (-0.27, 0.42, -0.12, 0.60, 0.0, 0.70), (0.12, 0.60, 0.27, 0.42, 0.335, 0.20)]
    body = path(*edge, (0.6, 0.5), (0.6, 1.8), (-0.6, 1.8), (-0.6, 0.5))
    folds = sum(fold(*f) for f in [(-0.16, 0.62, -0.10, 1.6, 0.045, 0.014), (0.15, 0.66, 0.08, 1.6, 0.045, 0.014), (-0.02, 0.8, -0.01, 1.7, 0.04, 0.010)])
    p.shadow(mask(body), 0.0, -0.004, 0.012, 0.3)
    p.piece(mask(body), color, torso() + folds, weave=cotton(11), depth=0.8, edge=0.010, round_=0.010, shine=0.03, tight=10)
    p.stitch(path(*edge) + [0, 0.026], 0.6, 0.0025, 0.5)


# ----------------------------------------------------------------------- Barong

def barong(p):
    """Barong Tagalog: thin cream cloth with embroidery down the front."""
    cream = (238, 229, 205)
    threads = 0.030 * np.sin(X / 0.0052 * 2 * np.pi) + 0.030 * np.sin(Y / 0.0052 * 2 * np.pi) + 0.03 * noise(0.001, 0.02, 41) + 0.03 * noise(0.02, 0.001, 42)
    shirt(p, cream, sheer=threads)
    p.rgb *= (1 - 0.05 * np.exp(-((np.abs(X) - 0.5) / 0.5) ** 2))[..., None]
    # The embroidery: flowers and leaves in two bands, joined below.
    sew = np.zeros((H, W), np.float32)

    def flower(x, y, r, turn=0.0):
        nonlocal sew
        t = np.arctan2(Y - y, X - x) + turn
        d = np.hypot(X - x, Y - y) / r
        petals = 0.62 + 0.38 * np.abs(np.cos(t * 2.5))
        ring = np.exp(-((d - petals) / 0.09) ** 2) + np.exp(-((d - petals * 0.62) / 0.07) ** 2) * 0.8
        heart = np.exp(-(d / 0.22) ** 2)
        sew = np.maximum(sew, np.clip(ring + heart, 0, 1) * (d < 1.4))

    def leaf(x, y, long, turn):
        nonlocal sew
        c, s = np.cos(turn), np.sin(turn)
        u, v = ((X - x) * c + (Y - y) * s) / long, (-(X - x) * s + (Y - y) * c) / long
        edge = 0.26 * np.sin(np.clip(u, 0, 1) * np.pi)
        inside = (u > 0) & (u < 1)
        sew = np.maximum(sew, (np.exp(-((np.abs(v) - edge) / 0.045) ** 2) + np.exp(-(v / 0.03) ** 2) * 0.7) * inside)

    for side in (-1, 1):
        for i, y in enumerate(np.arange(0.62, 1.8, 0.225)):
            x = side * 0.205
            flower(x, y, 0.064, i * 0.7)
            for k in (-1, 1):
                leaf(x, y + 0.112, 0.082, np.pi / 2 - k * 0.95)
                leaf(x, y + 0.112, 0.082, -np.pi / 2 + k * 0.95)
        for x in (0.105, 0.305):
            wave = path(*[(side * (x + 0.010 * np.sin(y * 28)), y) for y in np.arange(0.47 if x < 0.2 else 0.52, 1.8, 0.012)])
            sew = np.maximum(sew, line(wave, 0.0055))
            sew = np.maximum(sew, line(wave + [side * 0.018, 0], 0.003) * 0.8)
    sew = np.clip(blur(sew, 0.0006), 0, 1) * p.alpha
    raised = blur(sew, 0.0015)
    gy, gx = np.gradient(raised)
    light = 1 + np.clip((-gx * 0.6 - gy * 0.8) * 7, -0.4, 0.4)
    thread = np.float32([252, 247, 231]) / 255 * light[..., None]
    p.rgb *= (1 - 0.30 * blur(sew, 0.003))[..., None]
    p.rgb = p.rgb * (1 - sew[..., None] * 0.88) + thread * sew[..., None] * 0.88
    placket(p, cream, buttons=(0.56, 0.80, 1.04, 1.28, 1.52), width=0.055, button=(248, 243, 228))
    leaves(p, (243, 235, 213), tip=(-0.235, 0.625), weave=threads)


# ------------------------------------------------------------------------- All

def suit(color, tie_color, pattern=None, **more):
    def draw(p):
        shirt(p, under=True)
        placket(p, WHITE)
        tie(p, tie_color, pattern)
        leaves(p)
        jacket(p, color, **more)
    return draw, COLLAR


def shirt_only(tie_color, pattern):
    def draw(p):
        shirt(p)
        placket(p, WHITE)
        if tie_color:
            tie(p, tie_color, pattern)
        leaves(p)
    return draw, COLLAR


def simple(color, collar, **more):
    """Without a tie or a jacket, for a less formal photo."""
    def draw(p):
        shirt(p, color)
        placket(p, color, **more)
        leaves(p, collar)
    return draw, collar


def blazer(color, neck, **more):
    def draw(p):
        if neck == 'collar':
            shirt(p, under=True)
            placket(p, WHITE, width=0.055)
            leaves(p, tip=(-0.265, 0.62))
        else:
            blouse(p, neck=neck)
        jacket(p, color, wide=0.90, slim=0.035, pocket=False, **more)
    return draw, None if neck != 'collar' else COLLAR


ALL = {
    'suit_black': suit((38, 39, 44), (33, 52, 96), 'stripe', amount=0.09),
    'suit_navy': suit((36, 48, 82), (122, 26, 38), None, amount=0.07),
    'suit_gray': suit((92, 96, 104), (30, 44, 84), 'dot', amount=0.07),
    'shirt_tie': shirt_only((30, 44, 84), 'stripe'),
    'barong': (barong, (226, 216, 190)),
    'blazer_black': blazer((40, 40, 45), 'round', amount=0.09),
    'blazer_navy': blazer((38, 50, 84), 'collar', amount=0.07),
    'blazer_beige': blazer((196, 176, 148), 'round', amount=0.05),
    'blouse': shirt_only(None, None),
    'shirt_blue': simple((172, 196, 226), (184, 206, 233)),
    'polo_navy': simple((44, 58, 96), (50, 65, 106), buttons=(0.56, 0.76), width=0.062, low=0.92, button=(70, 84, 124)),
}

if __name__ == '__main__':
    out, names = sys.argv[1], sys.argv[2:] or list(ALL)
    for name in names:
        draw, inside = ALL[name]
        p = Picture()
        draw(p)
        p.save(f'{out}/{name}.webp')
        if inside:
            q = Picture()
            back(q, inside)
            q.save(f'{out}/{name}_back.webp')
        print(name)
