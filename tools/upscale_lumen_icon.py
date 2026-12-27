from PIL import Image, ImageFilter


from pathlib import Path

SRC = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-concept-4096.png")
OUT = str(Path(__file__).resolve().parents[1] / "lumen-app-icon-final-4096.png")


def main():
    image = Image.open(SRC).convert("RGB")
    image = image.resize((4096, 4096), Image.Resampling.LANCZOS)
    image = image.filter(ImageFilter.UnsharpMask(radius=1.2, percent=110, threshold=3))
    image.save(OUT, "PNG")
    print(f"out={OUT}")
    print(f"size={image.size}")


if __name__ == "__main__":
    main()
