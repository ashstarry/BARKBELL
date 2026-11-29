# SPDX-License-Identifier: AGPL-3.0-only
"""Crop the same rectangle (in points) from a reference and a screenshot and stack them, mockup on top.

  ios/tools/ui/zoom ref.png sim.png out.png X0 Y0 X1 Y1 [--scale 3] [--magnify 2]
"""
import argparse
from PIL import Image

ap = argparse.ArgumentParser(description=__doc__)
ap.add_argument("reference"); ap.add_argument("screenshot"); ap.add_argument("out")
ap.add_argument("rect", nargs=4, type=float, metavar="PT")
ap.add_argument("--scale", type=float, default=3)
ap.add_argument("--magnify", type=float, default=1)
a = ap.parse_args()
r = Image.open(a.reference).convert("RGB"); s = Image.open(a.screenshot).convert("RGB")
if s.size != r.size:
    s = s.resize(r.size, Image.LANCZOS)
box = tuple(int(v * a.scale) for v in a.rect)
top, bottom = r.crop(box), s.crop(box)
if a.magnify != 1:
    size = (int(top.width * a.magnify), int(top.height * a.magnify))
    top, bottom = top.resize(size, Image.NEAREST), bottom.resize(size, Image.NEAREST)
sheet = Image.new("RGB", (top.width, top.height * 2 + 6), (255, 0, 255))
sheet.paste(top, (0, 0)); sheet.paste(bottom, (0, top.height + 6))
sheet.save(a.out)
print(a.out)
