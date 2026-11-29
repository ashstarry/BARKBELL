# SPDX-License-Identifier: AGPL-3.0-only
"""Capture the original simulator's base_score arguments, deck labels and unrounded results."""
import json
import math
from pathlib import Path
import re
import runpy
import sys

PACKAGE = Path(__file__).resolve().parents[1]
SIM = PACKAGE.parents[2] / "prototypes-and-scripts/tcg_score_sim.py"
base_calls = {}


def capture(frame, event, value):
    if event == "return" and frame.f_code.co_name == "base_score" and Path(frame.f_code.co_filename) == SIM:
        base_calls[value] = {key: frame.f_locals[key] for key in frame.f_code.co_varnames[:frame.f_code.co_argcount]}


sys.setprofile(capture)
try:
    sim = runpy.run_path(str(SIM))
finally:
    sys.setprofile(None)

rows = []
tiers = dict(sim["TIERS"])
for stage, frequency, base, flat, add, times, description in sim["STAGES"]:
    score = sim["final_score"](base, flat, add, times)
    weekly = frequency * score
    deck = [dict(id=ident, star=len(stars) or 1) for ident, stars in re.findall(r"#(\d{3})(★*)", description)]
    rows.append(dict(stage=stage, description=description, deck=deck, frequency=frequency, workout=base_calls[base],
                     base=base, flat=flat, add=add, times=times, score=score, weekly=weekly,
                     threshold=tiers[sim["tier_of"](weekly)],
                     sessionsToTier=[math.ceil(cutoff / score) for cutoff in tiers.values()]))
(PACKAGE / "Tests/CardEngineTests/Golden/sim.json").write_text(json.dumps(rows, indent=2, ensure_ascii=False) + "\n")
