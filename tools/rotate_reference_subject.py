from PIL import Image, ImageDraw, ImageFilter
import math


SRC = "/var/folders/qs/nm4pt9711q95ks1b09wxy_100000gn/T/codex-clipboard-fe9acb3d-071d-4884-88d8-f08d21a76b85.png"
from pathlib import Path

OUT = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-reference-subject-rotated-true-4096.png")
MASK_OUT = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-reference-subject-mask.png")
S = 4096


def mix(c1, c2, t):
    return tuple(round(c1[i] * (1 - t) + c2[i] * t) for i in range(3))


def soft_palette_background():
    small = Image.new("RGB", (256, 256))
    px = small.load()
    anchors = [
        ((8, 28), (111, 56, 236)),
        ((58, 225), (0, 193, 239)),
        ((125, 20), (236, 65, 178)),
        ((210, 35), (255, 156, 48)),
        ((222, 120), (255, 91, 99)),
        ((178, 230), (119, 223, 143)),
        ((90, 150), (53, 116, 234)),
    ]
    for y in range(256):
        for x in range(256):
            weights = []
            for (ax, ay), _ in anchors:
                d = math.hypot((x - ax) / 1.08, y - ay)
                weights.append(1.0 / max(22.0, d) ** 1.85)
            total = sum(weights)
            rgb = [0.0, 0.0, 0.0]
            for weight, (_, color) in zip(weights, anchors):
                for i in range(3):
                    rgb[i] += color[i] * weight / total
            # Light center haze so the subject reads clearly, without becoming a white background.
            center = max(0.0, 1.0 - math.hypot((x - 128) / 118, (y - 132) / 118))
            c = tuple(round(v) for v in rgb)
            c = mix(c, (255, 238, 226), center * 0.18)
            px[x, y] = c
    return small.resize((S, S), Image.Resampling.BICUBIC).filter(ImageFilter.GaussianBlur(18))


def make_subject_alpha(rgb):
    # Hand-built mask in 4096 coordinates, based on the supplied reference image.
    # This avoids rotating the white reference background together with the subject.
    alpha = Image.new("L", rgb.size, 0)
    d = ImageDraw.Draw(alpha)

    # Back layer shadows and cards.
    d.rounded_rectangle((1088, 1655, 3838, 3600), radius=300, fill=255)
    d.rounded_rectangle((820, 1245, 3582, 3325), radius=310, fill=255)

    # Top editing canvas.
    d.rounded_rectangle((712, 532, 3335, 2950), radius=335, fill=255)

    # Stylus from the reference, extending to the right.
    d.polygon([
        (2930, 1665), (3215, 1385), (4096, 905),
        (4096, 1230), (3225, 1775), (2935, 1778)
    ], fill=255)
    d.ellipse((2850, 1510, 3205, 1835), fill=255)

    # Include original soft shadows close to the layer stack, but not the page background.
    alpha = alpha.filter(ImageFilter.GaussianBlur(7))
    alpha = alpha.filter(ImageFilter.MaxFilter(19))
    return alpha.filter(ImageFilter.GaussianBlur(2))


def main():
    src = Image.open(SRC).convert("RGB").resize((S, S), Image.Resampling.LANCZOS)
    alpha = make_subject_alpha(src)
    bbox = alpha.getbbox()
    if bbox is None:
        raise RuntimeError("subject mask is empty")

    subject = Image.new("RGBA", src.size, (0, 0, 0, 0))
    subject.paste(src.convert("RGBA"), (0, 0), alpha)
    subject = subject.crop(bbox)

    # Rotate the whole subject as one flattened unit: all internal graphics rotate together.
    rotated = subject.rotate(45, resample=Image.Resampling.BICUBIC, expand=True)

    # Scale to balanced app-icon padding after rotation.
    max_side = int(S * 0.80)
    scale = min(max_side / rotated.width, max_side / rotated.height)
    new_size = (round(rotated.width * scale), round(rotated.height * scale))
    rotated = rotated.resize(new_size, Image.Resampling.LANCZOS)

    out = soft_palette_background().convert("RGBA")

    # Soft global shadow under the rotated subject.
    shadow = Image.new("RGBA", out.size, (0, 0, 0, 0))
    shadow_alpha = rotated.split()[-1].filter(ImageFilter.GaussianBlur(42)).point(lambda v: round(v * 0.26))
    px = (S - rotated.width) // 2
    py = (S - rotated.height) // 2
    shadow.paste((12, 20, 42, 255), (px + 22, py + 70), shadow_alpha)
    out.alpha_composite(shadow)
    out.alpha_composite(rotated, (px, py))

    out.convert("RGB").save(OUT, "PNG")
    alpha.save(MASK_OUT, "PNG")
    print(f"out={OUT}")
    print(f"mask={MASK_OUT}")
    print(f"source_size={src.size}")
    print(f"rotated_subject_size={rotated.size}")


if __name__ == "__main__":
    main()
