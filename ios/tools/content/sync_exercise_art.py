# SPDX-License-Identifier: AGPL-3.0-only
"""Copy accepted exercise pictures into the app's asset catalog. Source assets stay read-only.

Run from the checkout root:  /opt/homebrew/bin/uv run --with pillow python3 ios/tools/content/sync_exercise_art.py
For every id in ios/App/Resources/ExerciseArt.json it writes Artwork.xcassets/ex_<slug>.imageset with a
1080 x 720 JPEG (quality 85, the encoding of the existing 200) made from
assets/production/images/08_exercises/ex_<slug>.png. Existing image sets are left alone unless --force is given.
The images are git-ignored on purpose (art is proprietary); Contents.json files are tracked.
"""
import json
import sys
from pathlib import Path

from PIL import Image

SOURCE = Path("assets/production/images/08_exercises")
CATALOG = Path("ios/App/Resources/Artwork.xcassets")
CONTENTS = {"images": [{"filename": "image.jpg", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}}


def sync(force=False):
    slugs = json.loads(Path("ios/App/Resources/ExerciseArt.json").read_text(encoding="utf-8"))
    written, missing = [], []
    for slug in sorted(set(slugs.values())):
        name = "ex_" + slug
        folder = CATALOG / f"{name}.imageset"
        if (folder / "image.jpg").is_file() and not force:
            continue
        source = SOURCE / f"{name}.png"
        if not source.is_file():
            missing.append(name)
            continue
        folder.mkdir(parents=True, exist_ok=True)
        with Image.open(source) as image:
            image.convert("RGB").resize((1080, 720), Image.LANCZOS).save(folder / "image.jpg", quality=85)
        (folder / "Contents.json").write_text(json.dumps(CONTENTS, indent=2) + "\n", encoding="utf-8")
        written.append(name)
    print(f"wrote {len(written)} image sets" + (": " + ", ".join(written) if written else ""))
    if missing:
        print("no accepted picture yet: " + ", ".join(missing))
        sys.exit(1)


if __name__ == "__main__":
    sync(force="--force" in sys.argv)
