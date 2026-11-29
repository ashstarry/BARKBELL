# SPDX-License-Identifier: AGPL-3.0-only
"""Compare a reference render with a simulator screenshot.

Writes into the output folder (default: the reference's folder):
  <name>-side.png      reference | screenshot, side by side
  <name>-overlay.png   50 % blend
  <name>-anaglyph.png  reference in red, screenshot in cyan: grey where they agree, colour fringes where they drift
  <name>-diff.png      absolute difference, amplified (black = identical)
  <name>-sheet.png     with --before: reference | before | after, labelled (the review sheet)
  <name>-offsets.txt   with --boxes boxes-<state>.json (from render-ref --boxes): for every prototype element, the
                       shift (dx, dy in points) that best aligns the app's pixels with the mockup's in that box
and prints the share of differing pixels outside the masked status bar.

  ios/tools/ui/compare ios/build/ui/09_logger/ref-rest.png ios/build/ui/09_logger/sim-rest.png \
      --name rest [--before old.png] [--ignore-top 62] [--scale 3]
"""
from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont, ImageOps, ImageStat

FONTS = Path(__file__).resolve().parents[2] / "App" / "Resources" / "Fonts"


def font(size: int) -> ImageFont.FreeTypeFont:
    for name in ("BarlowCondensed-ExtraBold.ttf", "BarlowCondensed-Bold.ttf"):
        if (FONTS / name).exists():
            return ImageFont.truetype(str(FONTS / name), size)
    return ImageFont.load_default()


def load(path: Path, size: tuple[int, int] | None = None) -> Image.Image:
    img = Image.open(path).convert("RGB")
    if size and img.size != size:
        print(f"compare: resizing {path.name} {img.size} -> {size}")
        img = img.resize(size, Image.LANCZOS)
    return img


def labelled(images: list[tuple[str, Image.Image]], gap: int = 24) -> Image.Image:
    w, h = images[0][1].size
    head = 110
    sheet = Image.new("RGB", (len(images) * w + (len(images) + 1) * gap, h + head + gap), (20, 20, 24))
    draw = ImageDraw.Draw(sheet)
    f = font(64)
    for i, (title, img) in enumerate(images):
        x = gap + i * (w + gap)
        draw.text((x, 26), title, fill=(184, 255, 0), font=f)
        sheet.paste(img, (x, head))
    return sheet


def best_shift(r: Image.Image, s: Image.Image, box: tuple[int, int, int, int], reach: int) -> tuple[int, int, float]:
    """Shift of the app image (pixels) that minimises the mean difference inside `box` of the reference."""
    x0, y0, x1, y1 = box
    target = r.crop(box)
    best = (0, 0, float("inf"))
    for dy in range(-reach, reach + 1):
        for dx in range(-reach, reach + 1):
            if x0 + dx < 0 or y0 + dy < 0 or x1 + dx > s.width or y1 + dy > s.height:
                continue
            err = ImageStat.Stat(ImageChops.difference(target, s.crop((x0 + dx, y0 + dy, x1 + dx, y1 + dy)))).mean[0]
            if err < best[2]:
                best = (dx, dy, err)
    return best


def offsets(ref: Image.Image, sim: Image.Image, boxes_path: Path, scale: float, out: Path) -> None:
    import json
    data = json.loads(boxes_path.read_text())
    boxes = data["boxes"] if isinstance(data, dict) else data
    r1 = ImageOps.grayscale(ref).resize((round(ref.width / scale), round(ref.height / scale)), Image.BOX)
    s1 = ImageOps.grayscale(sim).resize(r1.size, Image.BOX)
    lines = ["element                                   box (pt)                 dx    dy   residual",
             "(dx, dy: where the app's pixels sit relative to the mockup; + = right / down; 1 pt steps)"]
    for b in boxes:
        if b["w"] < 6 or b["h"] < 6 or b["tag"] in ("br", "tbody", "tr", "use"):
            continue
        box = (max(0, int(b["x"])), max(0, int(b["y"])), min(r1.width, int(b["x"] + b["w"])), min(r1.height, int(b["y"] + b["h"])))
        if box[2] - box[0] < 6 or box[3] - box[1] < 6:
            continue
        lo, hi = r1.crop(box).getextrema()
        if hi - lo < 16:  # a flat area has no position to measure
            continue
        dx, dy, err = best_shift(r1, s1, box, 8)
        label = (b["tag"] + ("." + b["cls"].replace(" ", ".") if b["cls"] else "") + (f' "{b["text"][:14]}"' if b["text"] else ""))
        flag = "  <-" if abs(dx) > 2 or abs(dy) > 2 else ""
        lines.append(f"{label[:40]:40}  {b['x']:6.1f},{b['y']:6.1f} {b['w']:5.1f}x{b['h']:5.1f}  {dx:+4d}  {dy:+4d}  {err:6.1f}{flag}")
    out.write_text("\n".join(lines) + "\n")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("reference", type=Path)
    ap.add_argument("screenshot", type=Path)
    ap.add_argument("--name", required=True)
    ap.add_argument("--before", type=Path, help="screenshot of the old build for the three-up sheet")
    ap.add_argument("--out", type=Path, help="output folder (default: the reference's folder)")
    ap.add_argument("--ignore-top", type=float, default=62, help="points of status bar to mask (default 62)")
    ap.add_argument("--scale", type=float, default=3)
    ap.add_argument("--ref-label", default="MOCKUP", help="title of the reference column")
    ap.add_argument("--boxes", type=Path, help="boxes-<state>.json from render-ref --boxes: report per-element offsets")
    ap.add_argument("--threshold", type=int, default=48, help="per-channel difference counted as a changed pixel")
    a = ap.parse_args()

    out = a.out or a.reference.parent
    out.mkdir(parents=True, exist_ok=True)
    ref = load(a.reference)
    sim = load(a.screenshot, ref.size)
    mask_h = int(a.ignore_top * a.scale)

    side = labelled([(a.ref_label, ref), ("APP", sim)])
    side.save(out / f"{a.name}-side.png")
    Image.blend(ref, sim, 0.5).save(out / f"{a.name}-overlay.png")

    gr, gs = ImageOps.grayscale(ref), ImageOps.grayscale(sim)
    Image.merge("RGB", (gr, gs, gs)).save(out / f"{a.name}-anaglyph.png")

    diff = ImageChops.difference(ref, sim)
    amp = diff.point(lambda v: min(255, v * 3))
    if mask_h:
        ImageDraw.Draw(amp).rectangle([0, 0, ref.width, mask_h], fill=(40, 0, 40))
    amp.save(out / f"{a.name}-diff.png")

    if a.before:
        before = load(a.before, ref.size)
        labelled([(a.ref_label, ref), ("BEFORE", before), ("AFTER", sim)]).save(out / f"{a.name}-sheet.png")

    if a.boxes:
        offsets(ref, sim, a.boxes, a.scale, out / f"{a.name}-offsets.txt")

    gray = ImageOps.grayscale(diff).crop((0, mask_h, ref.width, ref.height))
    hist = gray.histogram()
    changed = sum(hist[a.threshold:])
    total = gray.width * gray.height
    print(f"{a.name}: {100 * changed / total:.2f}% of pixels differ by >= {a.threshold} (status bar masked)")
    for kind in ("side", "overlay", "anaglyph", "diff") + (("sheet",) if a.before else ()):
        print(out / f"{a.name}-{kind}.png")


if __name__ == "__main__":
    main()
