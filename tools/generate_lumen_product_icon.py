from PIL import Image, ImageDraw, ImageFilter
import math
import os
import random


S = 4096
CARD = 2300
from pathlib import Path

OUT = str(Path(__file__).resolve().parents[1] / "lumen-product-icon-4096.png")


def mix(a, b, t):
    return tuple(round(a[i] * (1 - t) + b[i] * t) for i in range(3))


def background():
    """Soft palette field: color editing without hard segment borders."""
    random.seed(26)
    small = Image.new("RGB", (420, 420))
    px = small.load()
    anchors = [
        ((36, 46), (69, 85, 238)),
        ((64, 342), (13, 190, 232)),
        ((150, 90), (223, 70, 196)),
        ((232, 62), (255, 123, 92)),
        ((350, 86), (255, 216, 80)),
        ((330, 315), (80, 224, 154)),
        ((206, 270), (32, 132, 237)),
        ((360, 370), (244, 90, 132)),
    ]
    for y in range(420):
        for x in range(420):
            weights = []
            for (ax, ay), _ in anchors:
                d = math.hypot((x - ax) / 1.05, (y - ay) / 0.96)
                weights.append(1.0 / max(34.0, d) ** 1.78)
            total = sum(weights)
            c = [0.0, 0.0, 0.0]
            for w, (_, col) in zip(weights, anchors):
                for i in range(3):
                    c[i] += col[i] * w / total
            vignette = math.hypot((x - 210) / 245, (y - 214) / 245)
            color = tuple(round(v) for v in c)
            color = mix(color, (255, 244, 228), max(0, 1 - vignette) * 0.11)
            px[x, y] = color
    bg = small.resize((S, S), Image.Resampling.BICUBIC).filter(ImageFilter.GaussianBlur(28)).convert("RGBA")
    veil = Image.new("RGBA", (S, S), (255, 255, 255, 0))
    vd = ImageDraw.Draw(veil)
    vd.ellipse((-600, -780, 3200, 2300), fill=(255, 255, 255, 26))
    vd.ellipse((1200, 1300, 5100, 5000), fill=(255, 255, 255, 18))
    bg.alpha_composite(veil.filter(ImageFilter.GaussianBlur(90)))
    return bg


def rounded_mask(size, radius):
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size - 1, size - 1), radius=radius, fill=255)
    return mask


def draw_curve(draw, pts, fill, width):
    samples = []
    p = [pts[0]] + pts + [pts[-1]]
    for i in range(1, len(p) - 2):
        p0, p1, p2, p3 = p[i - 1], p[i], p[i + 1], p[i + 2]
        for step in range(36):
            t = step / 36
            t2 = t * t
            t3 = t2 * t
            x = 0.5 * (
                (2 * p1[0])
                + (-p0[0] + p2[0]) * t
                + (2 * p0[0] - 5 * p1[0] + 4 * p2[0] - p3[0]) * t2
                + (-p0[0] + 3 * p1[0] - 3 * p2[0] + p3[0]) * t3
            )
            y = 0.5 * (
                (2 * p1[1])
                + (-p0[1] + p2[1]) * t
                + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2
                + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3
            )
            samples.append((x, y))
    samples.append(pts[-1])
    draw.line(samples, fill=fill, width=width, joint="curve")


def top_layer():
    img = Image.new("RGBA", (CARD, CARD), (0, 0, 0, 0))
    mask = rounded_mask(CARD, 250)

    surface = Image.new("RGB", (CARD, CARD))
    px = surface.load()
    for y in range(CARD):
        ty = y / (CARD - 1)
        for x in range(CARD):
            tx = x / (CARD - 1)
            warm = mix((255, 134, 102), (255, 222, 78), min(1, tx * 1.15))
            cool = mix((29, 116, 242), (21, 208, 224), min(1, tx * 1.08))
            magenta = mix((215, 58, 210), (255, 104, 136), tx)
            c = mix(warm, cool, max(0, ty - 0.22) * 1.05)
            c = mix(c, magenta, max(0, 1 - abs(ty - 0.42) * 3.1) * 0.42)
            c = mix(c, (255, 250, 236), max(0, 1 - math.hypot(tx - 0.30, ty - 0.24) / 0.55) * 0.13)
            px[x, y] = c
    img.paste(surface.convert("RGBA"), (0, 0), mask)

    d = ImageDraw.Draw(img)

    # Before/after split and tonal fields, a compact sign for non-destructive editing.
    d.line((CARD * 0.50, 0, CARD * 0.50, CARD), fill=(255, 255, 255, 132), width=9)
    overlay = Image.new("RGBA", (CARD, CARD), (0, 0, 0, 0))
    od = ImageDraw.Draw(overlay)

    def wave(base, amp, phase, fill, left=0.0, right=1.0, bottom=1.0):
        top = []
        for i in range(100):
            t = i / 99
            x = CARD * (left + (right - left) * t)
            y = CARD * (base + math.sin(t * math.pi * 1.35 + phase) * amp)
            top.append((x, y))
        od.polygon(top + [(CARD * right, CARD * bottom), (CARD * left, CARD * bottom)], fill=fill)

    wave(0.38, 0.035, 0.45, (54, 65, 101, 80), 0.0, 0.50)
    wave(0.55, 0.048, 1.45, (25, 39, 79, 126), 0.0, 0.58)
    wave(0.48, 0.050, -0.4, (230, 65, 204, 94), 0.50, 1.0)
    wave(0.62, 0.042, 0.8, (0, 197, 234, 132), 0.36, 1.0)
    wave(0.72, 0.025, 0.2, (0, 120, 220, 90), 0.48, 1.0)
    img.alpha_composite(overlay.filter(ImageFilter.GaussianBlur(8)))

    curve = [
        (CARD * 0.08, CARD * 0.70),
        (CARD * 0.27, CARD * 0.64),
        (CARD * 0.45, CARD * 0.54),
        (CARD * 0.59, CARD * 0.39),
        (CARD * 0.72, CARD * 0.25),
        (CARD * 0.83, CARD * 0.20),
    ]
    draw_curve(d, curve, (255, 255, 255, 236), 25)
    for x, y in [(CARD * 0.27, CARD * 0.64), (CARD * 0.59, CARD * 0.39), (CARD * 0.83, CARD * 0.20)]:
        d.ellipse((x - 48, y - 48, x + 48, y + 48), fill=(255, 255, 255, 252), outline=(31, 44, 68, 62), width=5)

    sy = CARD * 0.82
    d.line((CARD * 0.18, sy, CARD * 0.64, sy), fill=(255, 255, 255, 210), width=16)
    d.line((CARD * 0.43, sy, CARD * 0.64, sy), fill=(104, 235, 246, 170), width=14)
    d.ellipse((CARD * 0.43 - 52, sy - 52, CARD * 0.43 + 52, sy + 52), fill=(255, 255, 255, 252), outline=(31, 44, 68, 56), width=5)
    for x in (CARD * 0.35, CARD * 0.55):
        d.line((x, sy - 38, x, sy + 38), fill=(255, 255, 255, 120), width=9)

    bx, by = CARD * 0.82, CARD * 0.86
    for i, h in enumerate([36, 58, 88, 122, 74]):
        d.rounded_rectangle((bx + i * 34, by - h, bx + i * 34 + 23, by), radius=8, fill=(255, 255, 255, 145))

    brush = Image.new("RGBA", (CARD, CARD), (0, 0, 0, 0))
    bd = ImageDraw.Draw(brush)
    for r, a in [(130, 28), (86, 64), (48, 118)]:
        for t in range(13):
            x = CARD * (0.67 + 0.014 * t)
            y = CARD * (0.61 - 0.018 * t + math.sin(t * 0.55) * 0.010)
            bd.ellipse((x - r, y - r * 0.45, x + r, y + r * 0.45), fill=(255, 250, 240, a))
    img.alpha_composite(brush.filter(ImageFilter.GaussianBlur(5)))

    d.rounded_rectangle((8, 8, CARD - 9, CARD - 9), radius=250, outline=(255, 255, 255, 224), width=20)
    d.rounded_rectangle((36, 36, CARD - 37, CARD - 37), radius=224, outline=(255, 255, 255, 52), width=5)
    return img


def simple_layer(c1, c2, grid=False):
    img = Image.new("RGBA", (CARD, CARD), (0, 0, 0, 0))
    mask = rounded_mask(CARD, 250)
    surface = Image.new("RGB", (CARD, CARD))
    px = surface.load()
    for y in range(CARD):
        ty = y / (CARD - 1)
        for x in range(CARD):
            tx = x / (CARD - 1)
            c = mix(mix(c1, c2, tx), (255, 255, 255), max(0, 1 - ty) * 0.11)
            px[x, y] = c
    img.paste(surface.convert("RGBA"), (0, 0), mask)
    d = ImageDraw.Draw(img)
    if grid:
        for i in range(8):
            p = (i + 1) * CARD / 9
            d.line((p, 0, p, CARD), fill=(255, 255, 255, 36), width=7)
            d.line((0, p, CARD, p), fill=(255, 255, 255, 36), width=7)
    d.rounded_rectangle((8, 8, CARD - 9, CARD - 9), radius=250, outline=(255, 255, 255, 150), width=18)
    return img


def draw_pencil():
    pen = Image.new("RGBA", (CARD, CARD), (0, 0, 0, 0))
    x0, y0 = CARD * 0.12, CARD * 0.76
    x1, y1 = CARD * 0.92, CARD * 0.67
    angle = math.atan2(y1 - y0, x1 - x0)
    length = math.hypot(x1 - x0, y1 - y0)
    patch = Image.new("RGBA", (int(length + 470), 430), (0, 0, 0, 0))
    d = ImageDraw.Draw(patch)
    y = 215
    half = 82
    d.rounded_rectangle((190, y - half, length + 150, y + half), radius=half, fill=(255, 255, 255, 250), outline=(190, 199, 212, 148), width=8)
    d.rounded_rectangle((length - 58, y - half, length + 160, y + half), radius=58, fill=(238, 242, 248, 255), outline=(176, 185, 198, 132), width=7)
    d.polygon([(42, y), (204, y - half), (204, y + half)], fill=(249, 251, 254, 255), outline=(145, 154, 168, 148))
    d.polygon([(25, y), (72, y - 27), (72, y + 27)], fill=(54, 62, 75, 248))
    d.line((315, y - 34, length - 200, y - 34), fill=(255, 255, 255, 118), width=11)
    patch = patch.rotate(math.degrees(angle), resample=Image.Resampling.BICUBIC, expand=True)
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    pen.alpha_composite(patch, (round(cx - patch.width / 2), round(cy - patch.height / 2)))
    return pen


def project(layer, scale=1.0):
    size = round(CARD * scale)
    layer = layer.resize((size, size), Image.Resampling.LANCZOS)
    diamond = layer.rotate(45, resample=Image.Resampling.BICUBIC, expand=True)
    return diamond.resize((diamond.width, round(diamond.height * 0.60)), Image.Resampling.LANCZOS)


def composite_layer(canvas, layer, center, dy, scale, shadow_alpha, blur):
    proj = project(layer, scale)
    x = round(center[0] - proj.width / 2)
    y = round(center[1] - proj.height / 2 + dy)
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    alpha = proj.split()[-1].filter(ImageFilter.GaussianBlur(blur)).point(lambda v: round(v * shadow_alpha / 255))
    shadow.paste((18, 25, 48, 255), (x + 24, y + 76), alpha)
    canvas.alpha_composite(shadow)
    canvas.alpha_composite(proj, (x, y))


def main():
    canvas = background()
    center = (S // 2, S // 2 + 130)

    bottom = simple_layer((30, 38, 52), (61, 73, 94), grid=False)
    middle = simple_layer((224, 221, 240), (248, 244, 255), grid=True)
    top = top_layer()
    top.alpha_composite(draw_pencil())

    composite_layer(canvas, bottom, center, 420, 0.96, 92, 62)
    composite_layer(canvas, middle, center, 180, 0.97, 66, 46)
    composite_layer(canvas, top, center, -100, 0.99, 76, 50)

    # Final gentle polish only; keep full square canvas with no corner mask.
    canvas = canvas.filter(ImageFilter.UnsharpMask(radius=1.4, percent=80, threshold=3))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    canvas.convert("RGB").save(OUT, "PNG", optimize=True)
    print(f"out={OUT}")
    print(f"size={canvas.size}")


if __name__ == "__main__":
    main()
