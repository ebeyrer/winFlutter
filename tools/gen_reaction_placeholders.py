#!/usr/bin/env python3
"""Write placeholder art for the 8 reactions.

The final art is an owner decision. Run this script from the repository
root: python3 tools/gen_reaction_placeholders.py
Each file is a 256x256 PNG with a flat colour and the label in the centre.
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

SIZE = 256

# wire name -> (label, background colour). Labels match ReactionKey.label.
REACTIONS = {
    "clown": ("Clown", (214, 69, 65)),
    "sad_trophy": ("Sad trophy", (211, 150, 30)),
    "weak": ("Weak", (88, 120, 160)),
    "facepalm": ("Facepalm", (140, 90, 160)),
    "snail": ("Snail", (70, 150, 110)),
    "yawn": ("Yawn", (90, 110, 190)),
    "skull": ("Skull", (70, 70, 80)),
    "try_again": ("Try again", (200, 100, 60)),
}

FONT_CANDIDATES = [
    "/System/Library/Fonts/Helvetica.ttc",
    "/Library/Fonts/Arial.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
]


def load_font(size):
    for path in FONT_CANDIDATES:
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            continue
    return ImageFont.load_default(size)


def main():
    out_dir = Path(__file__).resolve().parent.parent / "assets" / "reactions"
    out_dir.mkdir(parents=True, exist_ok=True)
    font = load_font(36)
    for wire, (label, colour) in REACTIONS.items():
        image = Image.new("RGB", (SIZE, SIZE), colour)
        draw = ImageDraw.Draw(image)
        draw.text(
            (SIZE / 2, SIZE / 2), label, font=font, fill="white", anchor="mm"
        )
        image.save(out_dir / f"{wire}.png")
        print(f"wrote {wire}.png")


if __name__ == "__main__":
    main()
