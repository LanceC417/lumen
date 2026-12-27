from PIL import Image, ImageDraw, ImageFilter
import math
import os


from pathlib import Path

OUT = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-corner-view-v2-4096.png")
S = 4096
CARD = 2400


def mix(a, b, t):
    return tuple(round(a[i] * (1 - t) + b[i] * t) for i in range(3))


def background():
    small = Image.new("RGB", (300, 300))
    px = small.load()
    anchors = [
        ((24, 38), (91, 72, 238)),
        ((42, 258), (0, 190, 235)),
        ((116, 58), (226, 57, 179)),
        ((198, 35), (255, 136, 72)),
        ((270, 102), (255, 214, 60)),
        ((235, 250), (100, 222, 150)),
        ((112, 205), (38, 126, 234)),
        ((270, 215), (245, 85, 122)),
    ]
    for y in range(300):
        for x in range(300):
            weights = []
            for (ax, ay), _ in anchors:
                d = math.hypot((x - ax) / 1.05, y - ay)
                weights.append(1.0 / max(26.0, d) ** 1.85)
            total = sum(weights)
            c = [0.0, 0.0, 0.0]
            for w, (_, col) in zip(weights, anchors):
                for i in range(3):
                    c[i] += col[i] * w / total
            haze = max(0, 1 - math.hypot((x - 150) / 138, (y - 148) / 130))
            color = tuple(round(v) for v in c)
            color = mix(color, (255, 238, 225), haze * 0.12)
            px[x, y] = color
    return small.resize((S, S), Image.Resampling.BICUBIC).filter(ImageFilter.GaussianBlur(34)).convert("RGBA")


def rounded_mask(size, radius):
    wh = (size, size) if isinstance(size, int) else size
    mask = Image.new("L", wh, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, wh[0] - 1, wh[1] - 1), radius=radius, fill=255)
    return mask


def draw_curve(draw, pts, fill, width):
    samples = []
    p = [pts[0]] + pts + [pts[-1]]
    for i in range(1, len(p) - 2):
        p0, p1, p2, p3 = p[i - 1], p[i], p[i + 1], p[i + 2]
        for step in range(32):
            t = step / 32
            t2, t3 = t * t, t * t * t
            x = 0.5 * ((2 * p1[0]) + (-p0[0] + p2[0]) * t + (2*p0[0] - 5*p1[0] + 4*p2[0] - p3[0]) * t2 + (-p0[0] + 3*p1[0] - 3*p2[0] + p3[0]) * t3)
            y = 0.5 * ((2 * p1[1]) + (-p0[1] + p2[1]) * t + (2*p0[1] - 5*p1[1] + 4*p2[1] - p3[1]) * t2 + (-p0[1] + 3*p1[1] - 3*p2[1] + p3[1]) * t3)
            samples.append((x, y))
    samples.append(pts[-1])
    draw.line(samples, fill=fill, width=width, joint="curve")


def top_card():
    img = Image.new("RGBA", (CARD, CARD), (0, 0, 0, 0))
    mask = rounded_mask(CARD, 210)
    surf = Image.new("RGB", (CARD, CARD))
    px = surf.load()
    for y in range(CARD):
        ty = y / (CARD - 1)
        for x in range(CARD):
            tx = x / (CARD - 1)
            if tx < 0.50:
                c = mix((54, 77, 112), (190, 199, 214), max(0, 1 - ty) * 0.62)
                c = mix(c, (88, 108, 139), tx * 0.28)
                wave = math.sin(tx * 8.2 + ty * 7.5) * 0.5 + 0.5
                c = mix(c, (142, 150, 174), wave * 0.10)
            else:
                u = (tx - 0.50) / 0.50
                top = mix((255, 184, 92), (236, 73, 133), u)
                bot = mix((0, 186, 226), (52, 101, 230), u)
                c = mix(top, bot, ty)
                c = mix(c, (158, 74, 222), max(0, 1 - abs(ty - 0.55) * 3) * 0.16)
            px[x, y] = c
    img.paste(surf.convert("RGBA"), (0, 0), mask)
    d = ImageDraw.Draw(img)

    # Local layer content stays square and orthogonal here; projection happens once later.
    d.line((CARD * 0.50, 0, CARD * 0.50, CARD), fill=(255, 255, 255, 154), width=9)

    waves = Image.new("RGBA", (CARD, CARD), (0, 0, 0, 0))
    wd = ImageDraw.Draw(waves)

    def wave_polygon(base, amp, phase, fill, left=0.0, right=1.0, bottom=1.0):
        top = []
        for i in range(96):
            t = i / 95
            x = CARD * (left + (right - left) * t)
            y = CARD * (base + math.sin(t * math.pi * 1.22 + phase) * amp)
            top.append((x, y))
        poly = top + [(CARD * right, CARD * bottom), (CARD * left, CARD * bottom)]
        wd.polygon(poly, fill=fill)

    wave_polygon(0.35, 0.035, 0.45, (50, 59, 91, 96), 0.0, 0.50, 1.0)
    wave_polygon(0.55, 0.040, 1.20, (21, 39, 78, 128), 0.0, 0.58, 1.0)
    wave_polygon(0.48, 0.055, -0.45, (192, 68, 207, 112), 0.50, 1.0, 1.0)
    wave_polygon(0.58, 0.045, 0.85, (24, 191, 231, 142), 0.36, 1.0, 1.0)
    wave_polygon(0.68, 0.030, 0.20, (0, 130, 220, 120), 0.48, 1.0, 1.0)
    waves = waves.filter(ImageFilter.GaussianBlur(7))
    img.alpha_composite(waves)

    curve = [
        (CARD * 0.09, CARD * 0.70),
        (CARD * 0.27, CARD * 0.63),
        (CARD * 0.43, CARD * 0.53),
        (CARD * 0.59, CARD * 0.38),
        (CARD * 0.71, CARD * 0.24),
        (CARD * 0.82, CARD * 0.20),
    ]
    draw_curve(d, curve, (255, 255, 255, 240), 23)
    for x, y in [(CARD * 0.27, CARD * 0.63), (CARD * 0.59, CARD * 0.38), (CARD * 0.82, CARD * 0.20)]:
        d.ellipse((x - 45, y - 45, x + 45, y + 45), fill=(255, 255, 255, 252), outline=(35, 48, 72, 62), width=5)

    # Slider: horizontal relative to the layer, matching the reference layout.
    sy = CARD * 0.82
    d.line((CARD * 0.18, sy, CARD * 0.64, sy), fill=(255, 255, 255, 214), width=15)
    d.line((CARD * 0.43, sy, CARD * 0.64, sy), fill=(120, 231, 246, 180), width=14)
    d.ellipse((CARD * 0.43 - 49, sy - 49, CARD * 0.43 + 49, sy + 49), fill=(255, 255, 255, 252), outline=(35, 48, 72, 58), width=5)
    for x in (CARD * 0.35, CARD * 0.55):
        d.line((x, sy - 36, x, sy + 36), fill=(255, 255, 255, 125), width=9)

    # Histogram glyph.
    bx, by = CARD * 0.82, CARD * 0.86
    for i, h in enumerate([34, 55, 83, 116, 68]):
        d.rounded_rectangle((bx + i * 33, by - h, bx + i * 33 + 22, by), radius=8, fill=(255, 255, 255, 150))

    # Soft retouch brush stroke from the reference, kept under the stylus.
    stroke = Image.new("RGBA", (CARD, CARD), (0, 0, 0, 0))
    sd = ImageDraw.Draw(stroke)
    for r, a in [(118, 32), (78, 68), (42, 120)]:
        for t in range(12):
            x = CARD * (0.66 + 0.016 * t)
            y = CARD * (0.61 - 0.018 * t + math.sin(t * 0.55) * 0.010)
            sd.ellipse((x - r, y - r * 0.45, x + r, y + r * 0.45), fill=(255, 250, 240, a))
    stroke = stroke.filter(ImageFilter.GaussianBlur(5))
    img.alpha_composite(stroke)

    # Card rim.
    d.rounded_rectangle((5, 5, CARD - 6, CARD - 6), radius=210, outline=(255, 255, 255, 232), width=18)
    d.rounded_rectangle((28, 28, CARD - 29, CARD - 29), radius=190, outline=(255, 255, 255, 64), width=4)
    return img


def simple_card(color1, color2, rim=(255, 255, 255, 150), grid=False):
    img = Image.new("RGBA", (CARD, CARD), (0, 0, 0, 0))
    mask = rounded_mask(CARD, 210)
    surf = Image.new("RGB", (CARD, CARD))
    px = surf.load()
    for y in range(CARD):
        ty = y / (CARD - 1)
        for x in range(CARD):
            tx = x / (CARD - 1)
            px[x, y] = mix(mix(color1, color2, tx), (255, 255, 255), max(0, 1 - ty) * 0.10)
    img.paste(surf.convert("RGBA"), (0, 0), mask)
    d = ImageDraw.Draw(img)
    if grid:
        for i in range(7):
            p = (i + 1) * CARD / 8
            d.line((p, 0, p, CARD), fill=(255, 255, 255, 42), width=6)
            d.line((0, p, CARD, p), fill=(255, 255, 255, 42), width=6)
    d.rounded_rectangle((5, 5, CARD - 6, CARD - 6), radius=210, outline=rim, width=16)
    return img


def project_layer(layer, scale=1.0, z=0):
    # A horizontal square plane viewed from above at 45 degrees, with a front corner facing the viewer.
    size = int(CARD * scale)
    layer = layer.resize((size, size), Image.Resampling.LANCZOS)
    diamond = layer.rotate(45, resample=Image.Resampling.BICUBIC, expand=True)
    h = round(diamond.height * 0.58)
    diamond = diamond.resize((diamond.width, h), Image.Resampling.LANCZOS)
    return diamond


def draw_pen_on_plane():
    # Full stylus drawn in layer coordinates, then projected with the top layer.
    pen = Image.new("RGBA", (CARD, CARD), (0, 0, 0, 0))
    d = ImageDraw.Draw(pen)
    # Lower third of layer, large enough to read as an M-pencil but still lying on the top card.
    x0, y0 = CARD * 0.09, CARD * 0.78
    x1, y1 = CARD * 0.93, CARD * 0.65
    angle = math.atan2(y1 - y0, x1 - x0)
    length = math.hypot(x1 - x0, y1 - y0)
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    # Draw horizontal stylus locally then rotate inside a patch.
    patch = Image.new("RGBA", (int(length + 460), 430), (0, 0, 0, 0))
    pd = ImageDraw.Draw(patch)
    y = 215
    half = 86
    pd.rounded_rectangle((190, y - half, length + 150, y + half), radius=half, fill=(255, 255, 255, 250), outline=(194, 202, 214, 150), width=8)
    pd.rounded_rectangle((length - 55, y - half, length + 162, y + half), radius=58, fill=(238, 242, 248, 255), outline=(178, 187, 199, 132), width=7)
    pd.polygon([(44, y), (202, y - half), (202, y + half)], fill=(248, 250, 253, 255), outline=(150, 158, 171, 150))
    pd.polygon([(25, y), (72, y - 27), (72, y + 27)], fill=(60, 67, 79, 246))
    pd.line((305, y - 36, length - 190, y - 36), fill=(255, 255, 255, 118), width=11)
    patch = patch.rotate(math.degrees(angle), resample=Image.Resampling.BICUBIC, expand=True)
    pen.alpha_composite(patch, (round(cx - patch.width / 2), round(cy - patch.height / 2)))
    return pen


def main():
    canvas = background()
    center = (S // 2, S // 2 + 92)

    layers = [
        (simple_card((31, 39, 52), (63, 75, 95), rim=(0, 0, 0, 80)), 0, 390, 0.95, 90, 58),
        (simple_card((225, 221, 240), (246, 242, 255), rim=(255, 255, 255, 170), grid=True), 0, 165, 0.96, 65, 44),
        (top_card(), 0, -105, 0.98, 75, 50),
    ]

    # Add pen to the top layer before projection, so it remains on the plane and respects perspective.
    top_with_pen = top_card()
    top_with_pen.alpha_composite(draw_pen_on_plane())
    layers[-1] = (top_with_pen, 0, -105, 0.98, 75, 50)

    for img, dx, dy, scale, shadow_alpha, blur in layers:
        proj = project_layer(img, scale=scale)
        x = round(center[0] - proj.width / 2 + dx)
        y = round(center[1] - proj.height / 2 + dy)

        shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        sh = proj.split()[-1].filter(ImageFilter.GaussianBlur(blur)).point(lambda v, a=shadow_alpha: round(v * a / 255))
        shadow.paste((18, 25, 48, 255), (x + 18, y + 72), sh)
        canvas.alpha_composite(shadow)
        canvas.alpha_composite(proj, (x, y))

    canvas.convert("RGB").save(OUT, "PNG")
    print(f"out={OUT}")
    print(f"size={canvas.size}")


if __name__ == "__main__":
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    main()
