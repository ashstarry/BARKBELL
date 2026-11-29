#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Draw the admin build's app icons (TASK-019): the main icon with a bold black corner band reading ADMIN.

    /opt/homebrew/bin/uv run --offline --with pillow python3 ios/tools/release/admin_icon.py

Reads assets/production/images/02_keyart/app_icon_main.png and watch_icon_main.png (proprietary art, not in the
repository) and writes the git-ignored PNGs of
  ios/App/Admin/AdminIcon.xcassets/AppIconAdmin.appiconset/       (phone, 1024 px)
  ios/App/Admin/WatchAdminIcon.xcassets/AppIconAdmin.appiconset/  (watch, 1024 px)
No new art: the band and its lettering are drawn here. Idempotent; the install scripts run it when a PNG is missing.
"""
import json
import pathlib
import sys

from PIL import Image, ImageDraw, ImageFont

ROOT = pathlib.Path(__file__).resolve().parents[3]
ART = ROOT / "assets" / "production" / "images" / "02_keyart"
IOS = ROOT / "ios"
FONT = IOS / "App" / "Resources" / "Fonts" / "Anton-Regular.ttf"
LIME = (184, 255, 0, 255)
BLACK = (0, 0, 0, 255)


def banded(source: pathlib.Path) -> Image.Image:
    icon = Image.open(source).convert("RGBA").resize((1024, 1024), Image.LANCZOS)
    size = icon.size[0]
    # A band 230 px thick across the top-right corner, drawn on a layer rotated 45 degrees.
    layer = Image.new("RGBA", (size * 2, size * 2), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    thickness = 230
    centre = size  # the layer's centre
    draw.rectangle([0, centre - thickness // 2, size * 2, centre + thickness // 2], fill=BLACK)
    draw.rectangle([0, centre - thickness // 2 + 14, size * 2, centre - thickness // 2 + 26], fill=LIME)
    draw.rectangle([0, centre + thickness // 2 - 26, size * 2, centre + thickness // 2 - 14], fill=LIME)
    font = ImageFont.truetype(str(FONT), 140)
    text = "ADMIN"
    box = draw.textbbox((0, 0), text, font=font)
    width, height = box[2] - box[0], box[3] - box[1]
    draw.text((centre - width / 2 - box[0], centre - height / 2 - box[1]), text, font=font, fill=LIME)
    rotated = layer.rotate(-45, resample=Image.BICUBIC)  # clockwise: the band runs down and to the right
    # The band's centre line is x - y = size - k: it cuts the top-right corner, leaving a small lime triangle. The
    # layer's centre (where the word sits) goes to the middle of that line's chord, (size - k/2, k/2).
    k = 400
    icon.paste(rotated, (-k // 2, k // 2 - size), rotated)
    return icon.convert("RGB")


def write(catalog: pathlib.Path, platform: str, source: pathlib.Path) -> pathlib.Path:
    folder = catalog / "AppIconAdmin.appiconset"
    folder.mkdir(parents=True, exist_ok=True)
    (catalog / "Contents.json").write_text(json.dumps({"info": {"author": "BARKBELL", "version": 1}}, indent=2) + "\n")
    contents = {"images": [{"filename": "AppIconAdmin.png", "idiom": "universal", "platform": platform,
                            "size": "1024x1024"}], "info": {"author": "BARKBELL", "version": 1}}
    (folder / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")
    out = folder / "AppIconAdmin.png"
    banded(source).save(out, optimize=True)
    return out


def main():
    for name in ["app_icon_main.png", "watch_icon_main.png"]:
        if not (ART / name).exists():
            sys.exit(f"admin_icon.py: missing {ART / name}")
    print(write(IOS / "App" / "Admin" / "AdminIcon.xcassets", "ios", ART / "app_icon_main.png"))
    print(write(IOS / "App" / "Admin" / "WatchAdminIcon.xcassets", "watchos", ART / "watch_icon_main.png"))


if __name__ == "__main__":
    main()
