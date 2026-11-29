#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Compare the watch's fixed words in code with the reviewed copy (assets/production/copy/watch_words.json).

Every ("ENGLISH", "ESPAÑOL") pair in the word tables must be an entry of the copy file, and every entry of the
copy file must appear in code. Run from the repository root: python3 ios/tools/watch/check_words.py
"""
import json, pathlib, re, sys

root = pathlib.Path(__file__).resolve().parents[3]
copy = json.loads((root / "assets/production/copy/watch_words.json").read_text())["words"]
reviewed = {(w["en"], w["es"]) for w in copy}
tables = [
    "ios/Packages/WatchLink/Sources/WatchLink/Word.swift",
    "ios/Watch/Screens/Kit/Words.swift",
    "ios/Watch/Screens/Pages/FinishPage.swift",
    "ios/Watch/Screens/Pages/IntervalPage.swift",
    "ios/Watch/Screens/Pages/MomentPage.swift",
    "ios/Watch/Screens/Pages/TodayPage.swift",
    "ios/WatchWidgets/Looks.swift",
]
pair = re.compile(r'\("([^"]+)",\s*"([^"]+)"\)|language == \.english \? "([^"]+)" : "([^"]+)"')
in_code = set()
for path in tables:
    for line in (root / path).read_text().splitlines():
        if not re.match(r"\s*case \.\w+: ", line):  # word tables only: `case .log: ("LOG SET", "ANOTAR")`
            continue
        for match in pair.finditer(line):
            en, es = (match.group(1), match.group(2)) if match.group(1) else (match.group(3), match.group(4))
            in_code.add((en, es))
bad = False
for en, es in sorted(in_code - reviewed):
    bad = True
    print(f"in code, not in the reviewed copy: {en!r} / {es!r}")
for en, es in sorted(reviewed - in_code):
    bad = True
    print(f"reviewed, not in code: {en!r} / {es!r}")
if bad:
    sys.exit(1)
print(f"WORDS MATCH ({len(reviewed)} entries)")
