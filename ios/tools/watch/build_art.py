#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Build the watch app's artwork catalog from the accepted production art.

    uv run --with pillow python3 ios/tools/watch/build_art.py

Reads assets/production/images (proprietary, not in the repository) and writes
ios/Watch/Screens/Art.xcassets. The PNGs are git-ignored; the catalog's Contents.json files are tracked.
Coach cut-outs: 512 px (shown at up to 256 pt @2x), palette-quantised to keep the watch bundle small.
"""
import json
import os
import sys

from PIL import Image, ImageDraw

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
SRC = os.path.join(ROOT, "assets", "production", "images")
OUT = os.path.join(ROOT, "ios", "Watch", "Screens", "Art.xcassets")
COACHES = ["mack", "roxie", "rocco", "vera"]
POSES = ["idle", "shout", "waiting", "proud", "care", "smirk", "avatar"]


def quantise(image, colours=256):
    return image.quantize(colors=colours, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.FLOYDSTEINBERG)


def imageset(name, image, scale="2x", lossless=False):
    folder = os.path.join(OUT, name + ".imageset")
    os.makedirs(folder, exist_ok=True)
    filename = name + ".png"
    (image if lossless else quantise(image)).save(os.path.join(folder, filename), optimize=True)
    contents = {"images": [{"idiom": "universal", "filename": filename, "scale": scale}],
                "info": {"author": "xcode", "version": 1}}
    with open(os.path.join(folder, "Contents.json"), "w") as f:
        json.dump(contents, f, indent=2)
        f.write("\n")
    return os.path.getsize(os.path.join(folder, filename))


def fit(image, width):
    height = round(image.height * width / image.width)
    return image.resize((width, height), Image.LANCZOS)


def pack_with_print(foil_name, card_name, width):
    """The pack foil with a card printed in its window (same geometry as the mockup's .pack .print)."""
    foil = Image.open(os.path.join(SRC, "02_keyart", foil_name)).convert("RGBA")
    card = Image.open(os.path.join(SRC, "07_cards", card_name)).convert("RGBA")
    w, h = foil.size
    x, y, pw, ph = round(w * .24), round(h * .132), round(w * .52), round(h * .736)
    # object-fit: cover, then scale 1.2 around 50% 30%
    scale = max(pw / card.width, ph / card.height) * 1.2
    big = card.resize((round(card.width * scale), round(card.height * scale)), Image.LANCZOS)
    ox = round((big.width - pw) * .5)
    oy = round((big.height - ph) * .3)
    window = big.crop((ox, oy, ox + pw, oy + ph))
    mask = Image.new("L", (pw, ph), 0)
    poly = [(0, .03), (.88, 0), (1, .08), (.99, .96), (.10, 1), (0, .94)]
    ImageDraw.Draw(mask).polygon([(px * pw, py * ph) for px, py in poly], fill=255)
    under = Image.new("RGBA", foil.size, (0, 0, 0, 0))
    under.paste(window, (x, y), mask)
    return fit(Image.alpha_composite(under, foil) if False else Image.alpha_composite(foil, under), width)


def main():
    if not os.path.isdir(SRC):
        sys.exit("assets/production/images not found — the art is not part of the repository")
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "Contents.json"), "w") as f:
        json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)
        f.write("\n")
    total = 0
    for coach in COACHES:
        for pose in POSES:
            source = Image.open(os.path.join(SRC, "01_coaches", f"coach_{coach}_{pose}.png")).convert("RGBA")
            total += imageset(f"coach_{coach}_{pose}", fit(source, 512))
        avatar = Image.open(os.path.join(SRC, "01_coaches", f"coach_{coach}_avatar.png")).convert("RGBA")
        total += imageset(f"coach_{coach}_face", fit(avatar, 168))
    total += imageset("pack_standard", pack_with_print("pack_standard.png", "card_001_barkbell_alpha.png", 288))
    total += imageset("pack_gold", fit(Image.open(os.path.join(SRC, "02_keyart", "pack_gold.png")).convert("RGBA"), 288))
    back = Image.open(os.path.join(SRC, "02_keyart", "card_back.png")).convert("RGB")
    total += imageset("card_back", fit(back, 144))
    # The wrist gets its own simpler mark (founder, 2026-11-26: the phone icon is too busy at watch size).
    watch_icon = os.path.join(SRC, "02_keyart", "watch_icon_main.png")
    icon = Image.open(watch_icon if os.path.exists(watch_icon) else os.path.join(SRC, "02_keyart", "app_icon_main.png")).convert("RGB").resize((1024, 1024), Image.LANCZOS)
    folder = os.path.join(OUT, "AppIcon.appiconset")
    os.makedirs(folder, exist_ok=True)
    icon.save(os.path.join(folder, "icon.png"), optimize=True)
    with open(os.path.join(folder, "Contents.json"), "w") as f:
        json.dump({"images": [{"filename": "icon.png", "idiom": "universal", "platform": "watchos", "size": "1024x1024"}],
                   "info": {"author": "xcode", "version": 1}}, f, indent=2)
        f.write("\n")
    print(f"wrote {OUT}: {total // 1024} KB of PNG")


if __name__ == "__main__":
    main()
