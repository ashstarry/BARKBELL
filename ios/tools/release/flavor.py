#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Resolve a flavour's identifiers from tools/release/Flavor.xcconfig (TASK-019), so scripts never spell them.

    flavor.py get <SETTING> [normal|admin]     print one setting, e.g. BARKBELL_BUNDLE_ID
    flavor.py ids [normal|admin]               print every BARKBELL_* identifier as KEY=value lines

Only the subset of xcconfig the flavour file uses is understood: `KEY = value` lines, `//` comments and nested
`$(NAME)` references. The flavour defaults to normal.
"""
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
REFERENCE = re.compile(r"\$\(([A-Za-z0-9_]+)\)")


def settings(flavor):
    values = {}
    for raw in (HERE / "Flavor.xcconfig").read_text().splitlines():
        line = raw.split("//", 1)[0].strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = (part.strip() for part in line.split("=", 1))
        values[key] = value
    if flavor not in ("normal", "admin"):
        sys.exit(f"flavor.py: unknown flavour {flavor!r} (normal or admin)")
    values["BARKBELL_FLAVOR"] = flavor
    return values


def resolve(values, key, depth=0):
    if depth > 20:
        sys.exit(f"flavor.py: {key} does not resolve")
    text = values.get(key, "")
    while True:
        match = None
        # Innermost reference first, so $(A_$(B)) works.
        for candidate in REFERENCE.finditer(text):
            match = candidate
        if match is None:
            return text
        text = text[: match.start()] + resolve(values, match.group(1), depth + 1) + text[match.end():]


def main(argv):
    if len(argv) >= 2 and argv[0] == "get":
        values = settings(argv[2] if len(argv) > 2 else "normal")
        print(resolve(values, argv[1]))
    elif argv and argv[0] == "ids":
        flavor = argv[1] if len(argv) > 1 else "normal"
        values = settings(flavor)
        for key in sorted(values):
            if key.startswith("BARKBELL_") and not key.endswith(("_normal", "_admin")):
                print(f"{key}={resolve(values, key)}")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
