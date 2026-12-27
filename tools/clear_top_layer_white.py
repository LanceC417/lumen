from PIL import Image, ImageDraw, ImageFilter
import math
import os


from pathlib import Path

SRC = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-4096-small-triangle-parallel.png")
OUT = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-4096-clean-top-layer.png")
MASK_OUT = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-4096-clean-top-layer-mask.png")
SURFACE_MASK_OUT = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-4096-clean-top-layer-surface-mask.png")


def make_object_mask(size):
    mask = Image.new("L", size, 0)
    d = ImageDraw.Draw(mask)

    # Sun disk and its soft rim/shadow.
    d.ellipse((1150, 1180, 1805, 1795), fill=255)

    # Small mountain, including the previous white outline and its glow.
    d.polygon([
        (960, 2505), (1120, 2260), (1310, 1845), (1510, 1505),
        (2225, 1765), (2345, 2055), (1695, 2635), (1085, 2560)
    ], fill=255)

    # Large mountain, including bright border and right-side cast shadow.
    d.polygon([
        (1870, 2405), (2075, 2275), (2150, 880), (3345, 1205),
        (3255, 1700), (2300, 2370)
    ], fill=255)
    d.polygon([
        (2100, 2290), (3275, 1540), (3240, 1845),
        (2360, 2495), (1885, 2445)
    ], fill=255)

    # Expand enough to remove halos, then keep a soft edge for blending.
    hard = mask.filter(ImageFilter.MaxFilter(111))
    soft = hard.filter(ImageFilter.GaussianBlur(18))
    return hard, soft


def gradient_fill(size, bbox):
    x0, y0, x1, y1 = bbox
    w = x1 - x0
    h = y1 - y0
    low_w = max(96, w // 8)
    low_h = max(96, h // 8)

    anchors = [
        ((520, 1810), (94, 83, 244)),
        ((1220, 1640), (220, 57, 211)),
        ((1550, 1380), (249, 67, 142)),
        ((2050, 760), (255, 161, 42)),
        ((2920, 1180), (255, 206, 35)),
        ((3480, 1640), (218, 230, 72)),
        ((2850, 2060), (82, 211, 170)),
        ((2180, 2585), (0, 184, 238)),
        ((1320, 2310), (70, 111, 246)),
    ]

    small = Image.new("RGB", (low_w, low_h))
    px = small.load()
    for yy in range(low_h):
        gy = y0 + (yy + 0.5) * h / low_h
        for xx in range(low_w):
            gx = x0 + (xx + 0.5) * w / low_w
            weights = []
            for (ax, ay), _ in anchors:
                dist = math.hypot((gx - ax) / 1.2, gy - ay)
                weights.append(1.0 / max(120.0, dist) ** 1.65)
            total = sum(weights)
            rgb = [0.0, 0.0, 0.0]
            for weight, (_, color) in zip(weights, anchors):
                for i in range(3):
                    rgb[i] += color[i] * weight / total
            px[xx, yy] = tuple(round(v) for v in rgb)

    return small.resize((w, h), Image.Resampling.BICUBIC).filter(ImageFilter.GaussianBlur(3))


def make_surface_mask(size):
    mask = Image.new("L", size, 0)
    d = ImageDraw.Draw(mask)

    # Top face of the colorful layer. This is intentionally close to the real
    # surface boundary because the small white triangle reaches near the front edge.
    d.polygon([
        (390, 1765), (2040, 670), (3775, 1585), (2095, 2910)
    ], fill=255)

    # Softer edge keeps the existing rim and corner lighting intact.
    return mask.filter(ImageFilter.GaussianBlur(18))


def count_bright_pixels(img, mask):
    rgb = img.convert("RGB")
    pix = rgb.load()
    m = mask.load()
    w, h = img.size
    total = 0
    bright = 0
    for y in range(0, h, 4):
        for x in range(0, w, 4):
            if m[x, y] > 128:
                total += 1
                r, g, b = pix[x, y]
                if r > 222 and g > 222 and b > 222:
                    bright += 1
    return bright, total


def main():
    img = Image.open(SRC).convert("RGB")
    hard, _ = make_object_mask(img.size)
    surface = make_surface_mask(img.size)

    fill = gradient_fill(img.size, (0, 0, img.width, img.height))

    fill = fill.filter(ImageFilter.GaussianBlur(2))

    result = Image.composite(fill, img, surface)
    result.save(OUT, "PNG")
    hard.save(MASK_OUT, "PNG")
    surface.save(SURFACE_MASK_OUT, "PNG")

    bright, total = count_bright_pixels(result, hard)
    print(f"out={OUT}")
    print(f"mask={MASK_OUT}")
    print(f"surface_mask={SURFACE_MASK_OUT}")
    print(f"size={result.size}")
    print(f"bright_pixels_in_removed_region_sample={bright}/{total}")


if __name__ == "__main__":
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    main()
