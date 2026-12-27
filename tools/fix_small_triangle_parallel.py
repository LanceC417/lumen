from PIL import Image, ImageDraw, ImageFilter, ImageChops
import math


from pathlib import Path

SRC = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-4096-reference-shape.png")
OUT = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-4096-small-triangle-parallel.png")
CHECK = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-4096-small-triangle-parallel-check.png")


def unit(v):
    n = math.hypot(v[0], v[1])
    return (v[0] / n, v[1] / n)


def normal(v):
    return (-v[1], v[0])


def slope(a, b):
    return (b[1] - a[1]) / (b[0] - a[0])


def mask_polygon(size, points, blur=0):
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).polygon(points, fill=255)
    if blur:
        mask = mask.filter(ImageFilter.GaussianBlur(blur))
    return mask


def gradient(size):
    small = Image.new("RGBA", (96, 96))
    px = small.load()
    for y in range(96):
        ty = y / 95
        for x in range(96):
            tx = x / 95
            # translucent white glass, with a little pink/blue inherited from layer lighting
            tl = (255, 255, 255, 150)
            tr = (255, 226, 244, 126)
            bl = (205, 218, 255, 104)
            br = (255, 244, 248, 118)
            top = [tl[i] * (1 - tx) + tr[i] * tx for i in range(4)]
            bot = [bl[i] * (1 - tx) + br[i] * tx for i in range(4)]
            c = tuple(round(top[i] * (1 - ty) + bot[i] * ty) for i in range(4))
            px[x, y] = c
    return small.resize(size, Image.Resampling.BICUBIC)


def main():
    img = Image.open(SRC).convert("RGBA")
    original = img.copy()
    size = img.size

    # Visible right/front edge of the colorful top square layer in this 4096 image.
    target_edge = ((2110, 3005), (3710, 1595))
    d = unit((target_edge[1][0] - target_edge[0][0], target_edge[1][1] - target_edge[0][1]))
    n = normal(d)

    # Remove the old rounded/curved small triangle only.
    erase_poly = [
        (1320, 2485), (1490, 1820), (1780, 1595),
        (2200, 1785), (2225, 2150), (1730, 2555)
    ]
    erase = mask_polygon(size, erase_poly, blur=34)
    blurred = img.filter(ImageFilter.GaussianBlur(58))
    img = Image.composite(blurred, img, erase)

    # Rebuild small triangle with a strictly straight base parallel to target_edge.
    # target_edge ratio is dx:dy = 1600:-1410 = 320:-282, so this base uses
    # the same integer ratio exactly: dx:dy = 640:-564.
    tri = [(1430, 2460), (2070, 1896), (1745, 1688)]

    tri_mask = mask_polygon(size, tri, blur=2)

    # soft shadow offset on the same plate
    shadow = Image.new("L", size, 0)
    ImageDraw.Draw(shadow).polygon([(x + 18, y + 24) for x, y in tri], fill=95)
    shadow = shadow.filter(ImageFilter.GaussianBlur(24))
    img.alpha_composite(Image.composite(
        Image.new("RGBA", size, (40, 50, 130, 32)),
        Image.new("RGBA", size, (0, 0, 0, 0)),
        shadow,
    ))

    img.alpha_composite(Image.composite(gradient(size), Image.new("RGBA", size, (0, 0, 0, 0)), tri_mask))

    edge = Image.new("RGBA", size, (0, 0, 0, 0))
    ed = ImageDraw.Draw(edge)
    # Draw the base as an explicitly straight segment; highlights around sides stay straight too.
    ed.line(tri + [tri[0]], fill=(255, 255, 255, 48), width=28, joint="curve")
    ed.line(tri + [tri[0]], fill=(255, 255, 255, 186), width=10, joint="curve")
    ed.line([tri[0], tri[1]], fill=(255, 255, 255, 232), width=14)
    img.alpha_composite(edge)

    img.convert("RGB").save(OUT, "PNG")

    check = img.copy()
    cd = ImageDraw.Draw(check)
    cd.line(target_edge, fill=(0, 255, 80, 255), width=14)
    cd.line([tri[0], tri[1]], fill=(255, 0, 0, 255), width=14)
    check.convert("RGB").save(CHECK, "PNG")

    print(f"target_edge={target_edge}")
    print(f"small_triangle_base={(tri[0], tri[1])}")
    print(f"target_slope={slope(*target_edge):.6f}")
    print(f"small_triangle_base_slope={slope(tri[0], tri[1]):.6f}")
    print(f"out={OUT}")
    print(f"check={CHECK}")


if __name__ == "__main__":
    main()
