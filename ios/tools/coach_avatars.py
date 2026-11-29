# SPDX-License-Identifier: AGPL-3.0-only
"""TASK-014: crop the coach art BARKBELL already has into the small pictures the outside-the-app surfaces need.

    /opt/homebrew/bin/uv run --offline --with pillow python3 ios/tools/coach_avatars.py [--sheet out.png]

Writes (all git-ignored, proprietary art; nothing new is drawn, only cropped and put on a flat ground):
- App/Resources/CoachMessages.xcassets/msg_<coach>_<mood>.imageset/msg.png — the sender's face of a coach message
  (Part A): a square head crop of `assets/production/images/01_coaches/coach_<coach>_<mood>.png` on the mood's colour.
- Shared/WidgetArt.xcassets/w_invite_coaches.imageset/image.png — the four coaches from the splash art
  (`02_keyart/splash_four_coaches.png`) for the widgets' "pick your coach" state (Part D).
- Shared/WidgetArt.xcassets/w_avatar_<coach>.imageset/image.png — small round-ready faces from `coach_<coach>_avatar.png`
  for the medium widget's invite row.
The Contents.json files are written too (they are tracked; the PNGs are not).
"""
import json
import os
import sys

from PIL import Image

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
IOS = os.path.join(ROOT, "ios")
COACHES = ["mack", "roxie", "rocco", "vera"]
MOODS = ["impatient", "shout", "waiting", "care"]
# The grounds of the widget's moods (`WidgetInk`): impatient yellow, shout red, waiting lime, care warm.
GROUND = {"impatient": (0xFF, 0xD4, 0x00), "shout": (0xFF, 0x24, 0x24), "waiting": (0xB8, 0xFF, 0x00),
          "care": (0xF4, 0xBE, 0x8E)}
# Head boxes (x, y, size) in the 1024 px source where the automatic guess (top of the figure) misses.
OVERRIDES = {
    ("mack", "impatient"): (320, 0, 400), ("mack", "shout"): (310, 0, 420), ("mack", "waiting"): (390, 0, 420),
    ("mack", "care"): (310, 0, 400),
    ("roxie", "impatient"): (250, 0, 430), ("roxie", "shout"): (270, 20, 430), ("roxie", "waiting"): (280, 0, 430),
    ("roxie", "care"): (270, 0, 430),
    ("rocco", "impatient"): (290, 0, 420), ("rocco", "shout"): (310, 0, 420), ("rocco", "waiting"): (390, 0, 420),
    ("rocco", "care"): (310, 0, 420),
    ("vera", "impatient"): (250, 0, 440), ("vera", "shout"): (280, 0, 440), ("vera", "waiting"): (280, 0, 440),
    ("vera", "care"): (320, 0, 440),
}
AVATAR = 300


def source(*parts):
    return os.path.join(ROOT, "assets", "production", "images", *parts)


def head_box(im):
    """A square around the head: the figure's top, centred on the top band's ink."""
    alpha = im.split()[3]
    top = alpha.getbbox()[1]
    band = alpha.crop((0, top, im.width, top + 150)).getbbox()
    cx = (band[0] + band[2]) / 2
    size = 400
    x = int(max(0, min(im.width - size, cx - size / 2)))
    y = int(max(0, top - 20))
    return x, y, size


def avatar(coach, mood):
    im = Image.open(source("01_coaches", f"coach_{coach}_{mood}.png")).convert("RGBA")
    x, y, size = OVERRIDES.get((coach, mood)) or head_box(im)
    face = im.crop((x, y, x + size, y + size)).resize((AVATAR, AVATAR), Image.LANCZOS)
    ground = Image.new("RGBA", (AVATAR, AVATAR), GROUND[mood] + (255,))
    ground.alpha_composite(face)
    return ground.convert("RGB")


def write_set(catalog, name, filename, image):
    folder = os.path.join(catalog, name + ".imageset")
    os.makedirs(folder, exist_ok=True)
    image.save(os.path.join(folder, filename), optimize=True)
    with open(os.path.join(folder, "Contents.json"), "w") as f:
        json.dump({"images": [{"idiom": "universal", "filename": filename}],
                   "info": {"version": 1, "author": "BARKBELL"}}, f, indent=2)
        f.write("\n")
    return os.path.join(folder, filename)


def catalog(path):
    os.makedirs(path, exist_ok=True)
    contents = os.path.join(path, "Contents.json")
    if not os.path.exists(contents):
        with open(contents, "w") as f:
            json.dump({"info": {"version": 1, "author": "BARKBELL"}}, f, indent=2)
            f.write("\n")
    return path


def main():
    written = []
    messages = catalog(os.path.join(IOS, "App", "Resources", "CoachMessages.xcassets"))
    for coach in COACHES:
        for mood in MOODS:
            written.append(write_set(messages, f"msg_{coach}_{mood}", "msg.png", avatar(coach, mood)))
    widget = os.path.join(IOS, "Shared", "WidgetArt.xcassets")
    splash = Image.open(source("02_keyart", "splash_four_coaches.png")).convert("RGB")
    # The four heads and shoulders, wider than tall like the widget's panel (it fills and keeps the top).
    group = splash.crop((0, 40, 1024, 860)).resize((600, 480), Image.LANCZOS)
    written.append(write_set(widget, "w_invite_coaches", "image.png", group))
    for coach in COACHES:
        im = Image.open(source("01_coaches", f"coach_{coach}_avatar.png")).convert("RGBA")
        bbox = im.split()[3].getbbox()
        side = min(bbox[2] - bbox[0], 820)
        cx = (bbox[0] + bbox[2]) // 2
        face = im.crop((cx - side // 2, bbox[1], cx + side // 2, bbox[1] + side)).resize((96, 96), Image.LANCZOS)
        ground = Image.new("RGBA", (96, 96), (0xF3, 0xEB, 0xD3, 255))
        ground.alpha_composite(face)
        written.append(write_set(widget, f"w_avatar_{coach}", "image.png", ground.convert("RGB")))
    if "--sheet" in sys.argv:
        out = sys.argv[sys.argv.index("--sheet") + 1]
        sheet = Image.new("RGB", (len(MOODS) * 160, len(COACHES) * 160 + 260), (20, 20, 24))
        for r, coach in enumerate(COACHES):
            for c, mood in enumerate(MOODS):
                sheet.paste(avatar(coach, mood).resize((150, 150)), (c * 160 + 5, r * 160 + 5))
        sheet.paste(group.resize((300, 240)), (5, len(COACHES) * 160 + 10))
        sheet.save(out)
    for path in written:
        print(path)


if __name__ == "__main__":
    main()
