from PIL import Image, ImageDraw, ImageFilter
import math


from pathlib import Path

OUT = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-2d-photo-edit-4096.png")

S = 4096


def lerp(a, b, t):
    return int(a + (b - a) * t)


def mix(c1, c2, t):
    return tuple(lerp(c1[i], c2[i], t) for i in range(3))


def rounded_mask(size, radius):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius=radius, fill=255)
    return m


def radial_background():
    small = Image.new("RGB", (256, 256))
    px = small.load()
    for y in range(256):
        for x in range(256):
            nx = (x - 128) / 128
            ny = (y - 128) / 128
            d = min(1, math.hypot(nx * 0.85, ny))
            base = mix((250, 248, 244), (226, 231, 237), d)
            warm = max(0, 1 - math.hypot((x - 192) / 128, (y - 64) / 128))
            cool = max(0, 1 - math.hypot((x - 42) / 128, (y - 204) / 128))
            c = mix(base, (255, 242, 226), warm * 0.22)
            c = mix(c, (229, 239, 255), cool * 0.18)
            px[x, y] = c
    return small.resize((S, S), Image.Resampling.BICUBIC)


def card_gradient(size, left, right, top_boost=(255, 255, 255)):
    w, h = size
    small = Image.new("RGB", (128, 128))
    px = small.load()
    for y in range(128):
        ty = y / 127
        for x in range(128):
            tx = x / 127
            c = mix(left, right, tx)
            c = mix(c, top_boost, max(0, 1 - ty) * 0.16)
            px[x, y] = c
    return small.resize(size, Image.Resampling.BICUBIC)


def image_surface(size):
    w, h = size
    left = Image.new("RGB", (256, 192))
    right = Image.new("RGB", (256, 192))
    lpx, rpx = left.load(), right.load()
    for y in range(192):
        ty = y / 191
        for x in range(256):
            tx = x / 255
            lc = mix((72, 88, 116), (151, 164, 187), tx)
            lc = mix(lc, (42, 58, 86), ty * 0.42)
            lc = mix(lc, (110, 124, 156), (math.sin(tx * 5.5 + ty * 2.2) * 0.5 + 0.5) * 0.12)
            top = mix((255, 160, 112), (236, 76, 126), tx)
            bot = mix((8, 181, 232), (74, 108, 232), tx)
            rc = mix(top, bot, ty)
            rc = mix(rc, (132, 84, 224), max(0, 1 - abs(tx - 0.73) * 3.2) * 0.14)
            lpx[x, y] = lc
            rpx[x, y] = rc

    left = left.resize(size, Image.Resampling.BICUBIC)
    right = right.resize(size, Image.Resampling.BICUBIC)
    split = Image.new("L", size, 0)
    sd = ImageDraw.Draw(split)
    sd.polygon([
        (int(w * 0.535), 0),
        (w, 0),
        (w, h),
        (int(w * 0.472), h)
    ], fill=255)
    split = split.filter(ImageFilter.GaussianBlur(1.5))
    return Image.composite(right, left, split).filter(ImageFilter.GaussianBlur(0.6))


def paste_card(base, box, radius, fill, shadow_color=(0, 0, 0), shadow_alpha=70, shadow_offset=(0, 32), blur=46, stroke=None):
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    mask = rounded_mask((w, h), radius)
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sm = Image.new("L", (w, h), 0)
    ImageDraw.Draw(sm).rounded_rectangle((0, 0, w - 1, h - 1), radius=radius, fill=shadow_alpha)
    sm = sm.filter(ImageFilter.GaussianBlur(blur))
    shadow.paste((*shadow_color, 255), (x0 + shadow_offset[0], y0 + shadow_offset[1]), sm)
    base.alpha_composite(shadow)
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    layer.paste(fill.convert("RGBA"), (x0, y0), mask)
    base.alpha_composite(layer)
    if stroke:
        d = ImageDraw.Draw(base)
        d.rounded_rectangle(box, radius=radius, outline=stroke[0], width=stroke[1])
    return mask


def draw_curve(draw, points, color, width):
    # Catmull-Rom spline through points.
    samples = []
    pts = [points[0]] + points + [points[-1]]
    for i in range(1, len(pts) - 2):
        p0, p1, p2, p3 = pts[i - 1], pts[i], pts[i + 1], pts[i + 2]
        for step in range(36):
            t = step / 36
            t2, t3 = t * t, t * t * t
            x = 0.5 * ((2 * p1[0]) + (-p0[0] + p2[0]) * t + (2*p0[0] - 5*p1[0] + 4*p2[0] - p3[0]) * t2 + (-p0[0] + 3*p1[0] - 3*p2[0] + p3[0]) * t3)
            y = 0.5 * ((2 * p1[1]) + (-p0[1] + p2[1]) * t + (2*p0[1] - 5*p1[1] + 4*p2[1] - p3[1]) * t2 + (-p0[1] + 3*p1[1] - 3*p2[1] + p3[1]) * t3)
            samples.append((x, y))
    samples.append(points[-1])
    draw.line(samples, fill=color, width=width, joint="curve")


def draw_rotated_polygon(base, points, center, angle_deg, fill, outline=None, width=1):
    a = math.radians(angle_deg)
    ca, sa = math.cos(a), math.sin(a)
    out = []
    for x, y in points:
        rx = center[0] + x * ca - y * sa
        ry = center[1] + x * sa + y * ca
        out.append((rx, ry))
    d = ImageDraw.Draw(base)
    d.polygon(out, fill=fill)
    if outline:
        d.line(out + [out[0]], fill=outline, width=width, joint="curve")


def paste_rotated_stylus(base, center, angle_deg):
    local = Image.new("RGBA", (520, 170), (0, 0, 0, 0))
    d = ImageDraw.Draw(local)
    d.rounded_rectangle((45, 52, 365, 118), radius=34, fill=(255, 255, 255, 246), outline=(196, 203, 214, 150), width=4)
    d.rounded_rectangle((325, 52, 392, 118), radius=22, fill=(236, 240, 246, 255), outline=(170, 178, 192, 120), width=3)
    d.polygon([(386, 53), (476, 85), (386, 117)], fill=(250, 251, 253, 255), outline=(146, 155, 170, 150))
    d.polygon([(458, 75), (492, 85), (458, 95)], fill=(63, 68, 78, 245))
    d.line((105, 84, 292, 84), fill=(255, 255, 255, 110), width=4)
    local = local.rotate(angle_deg, resample=Image.Resampling.BICUBIC, expand=True)
    base.alpha_composite(local, (round(center[0] - local.width / 2), round(center[1] - local.height / 2)))


def main():
    img = radial_background().convert("RGBA")

    # Layer stack: explicit but quiet.
    paste_card(
        img, (760, 1265, 3420, 3270), 320,
        card_gradient((2660, 2005), (35, 43, 57), (76, 88, 106), (115, 126, 142)),
        shadow_alpha=78, shadow_offset=(0, 80), blur=70,
        stroke=((25, 32, 42, 90), 5)
    )
    paste_card(
        img, (620, 1025, 3280, 3030), 320,
        card_gradient((2660, 2005), (210, 215, 223), (246, 244, 239), (255, 255, 255)),
        shadow_alpha=58, shadow_offset=(0, 54), blur=62,
        stroke=((255, 255, 255, 165), 6)
    )

    top_box = (760, 720, 3360, 2740)
    x0, y0, x1, y1 = top_box
    w, h = x1 - x0, y1 - y0
    top_shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sm = rounded_mask((w, h), 300).filter(ImageFilter.GaussianBlur(44))
    top_shadow.paste((30, 45, 80, 58), (x0, y0 + 42), sm)
    img.alpha_composite(top_shadow)

    surface = image_surface((w, h)).convert("RGBA")
    top_mask = rounded_mask((w, h), 300)
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    layer.paste(surface, (x0, y0), top_mask)
    img.alpha_composite(layer)

    d = ImageDraw.Draw(img)
    d.rounded_rectangle(top_box, radius=300, outline=(255, 255, 255, 215), width=12)
    d.rounded_rectangle((x0 + 18, y0 + 18, x1 - 18, y1 - 18), radius=282, outline=(255, 255, 255, 60), width=3)

    # Before/after split.
    split_top = (2050, y0 + 10)
    split_bot = (1925, y1 - 10)
    d.line([split_top, split_bot], fill=(255, 255, 255, 210), width=10)

    # Small histogram glyph, integrated into image rather than a UI panel.
    bars = [42, 72, 105, 145, 92, 60]
    bx, by = x0 + 260, y1 - 415
    for i, bh in enumerate(bars):
        d.rounded_rectangle((bx + i * 58, by - bh, bx + i * 58 + 34, by), radius=14, fill=(255, 255, 255, 160))

    # Adjustment curve.
    curve_pts = [(x0 + 315, y1 - 345), (x0 + 1030, y1 - 450), (x0 + 1590, y1 - 910), (x0 + 2125, y0 + 470)]
    draw_curve(d, curve_pts, (255, 255, 255, 236), 22)
    for cx, cy in curve_pts:
        d.ellipse((cx - 56, cy - 56, cx + 56, cy + 56), fill=(255, 255, 255, 245), outline=(36, 49, 72, 50), width=5)

    # Minimal exposure slider.
    sy = y1 - 250
    sx0, sx1 = x0 + 760, x0 + 1960
    d.line((sx0, sy, sx1, sy), fill=(255, 255, 255, 185), width=18)
    d.line((x0 + 1380, sy, sx1, sy), fill=(98, 220, 240, 205), width=18)
    knob = (x0 + 1285, sy)
    d.ellipse((knob[0] - 58, knob[1] - 58, knob[0] + 58, knob[1] + 58), fill=(255, 255, 255, 245), outline=(44, 52, 70, 45), width=5)

    # Soft retouch mask stroke.
    mask_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    md = ImageDraw.Draw(mask_layer)
    stroke_points = [(2520, 1710), (2635, 1625), (2775, 1570), (2920, 1525)]
    for r, alpha in [(120, 34), (82, 62), (48, 120)]:
        for px, py in stroke_points:
            md.ellipse((px - r, py - r * 0.55, px + r, py + r * 0.55), fill=(255, 246, 238, alpha))
    mask_layer = mask_layer.filter(ImageFilter.GaussianBlur(5))
    img.alpha_composite(mask_layer)

    # Compact M-Pencil hint, fully inside the top card.
    nib_center = (2960, 1430)
    nib_shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sd = ImageDraw.Draw(nib_shadow)
    sd.ellipse((nib_center[0] - 145, nib_center[1] - 68, nib_center[0] + 145, nib_center[1] + 68), fill=(30, 45, 80, 42))
    nib_shadow = nib_shadow.filter(ImageFilter.GaussianBlur(18))
    img.alpha_composite(nib_shadow)
    paste_rotated_stylus(img, nib_center, -28)

    img.save(OUT, "PNG")
    print(f"out={OUT}")
    print(f"size={img.size}")


if __name__ == "__main__":
    main()
