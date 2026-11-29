# SPDX-License-Identifier: AGPL-3.0-only
"""Audit the literal localization call sites and bilingual printf formats in a Swift project."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import textwrap

TOKEN = re.compile(r'//[^\n]*|/\*|#*"{3}|#*"|[A-Za-z_]\w*|\S')
FORMAT = re.compile(r"%%|%(?:\d+\$)?[-+ #0']*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|ll|[hlLjztq])?[@diuoxXfFeEgGaAcCsSp]")
ESCAPE = re.compile(r'\\(?:u\{([0-9A-Fa-f]+)\}|(.))', re.DOTALL)


def decode(match):
    if match[1]:
        return chr(int(match[1], 16))
    return {"n": "\n", "t": "\t", "r": "\r", "0": "\0"}.get(match[2], match[2])


def string_end(source, start, opener):
    hashes = opener.count("#")
    close = opener[hashes:] + "#" * hashes
    escape = "\\" + "#" * hashes
    i = start
    interpolation = False
    while i < len(source):
        if source.startswith(close, i):
            return i + len(close), source[start:i], interpolation
        if source.startswith(escape + "(", i):
            interpolation = True
            i += len(escape) + 1
            depth = 1
            while depth and i < len(source):
                if source[i] == '"':
                    i, _, _ = string_end(source, i + 1, '"')
                else:
                    depth += int(source[i] == "(") - int(source[i] == ")")
                    i += 1
        elif source.startswith(escape, i):
            i += len(escape) + 1
        else:
            i += 1
    return i, "", True


def tokens(source):
    i = 0
    while match := TOKEN.search(source, i):
        word = match[0]
        i = match.end()
        if word.startswith("//"):
            continue
        if word == "/*":
            depth = 1
            for marker in re.finditer(r"/\*|\*/", source[i:]):
                depth += 1 if marker[0] == "/*" else -1
                if depth == 0:
                    i += marker.end()
                    break
            else:
                return
        elif word.endswith('"'):
            i, content, dynamic = string_end(source, i, word)
            if word.startswith("#"):
                content = content.replace("\\" + "#" * word.count("#"), "\\")
            if word.endswith('"""'):
                content = textwrap.dedent(content.removeprefix("\n")).rstrip("\n")
            yield ("literal", None if dynamic else ESCAPE.sub(decode, content))
        else:
            yield word


def used_keys(roots):
    used = set()
    for root in roots:
        for path in sorted(root.rglob("*.swift")):
            seq = list(tokens(path.read_text(encoding="utf-8")))
            for pos, word in enumerate(seq):
                if word == "String" and seq[pos+1:pos+4] == ["(", "localized", ":"]:
                    arg = pos + 4
                elif word in ("Text", "LocalizedStringKey", "text", "rewardText") and seq[pos+1:pos+2] == ["("]:
                    arg = pos + 2
                else:
                    continue
                if arg + 1 < len(seq) and isinstance(seq[arg], tuple) and seq[arg][1] is not None and seq[arg+1] in (",", ")"):
                    used.add(seq[arg][1])
    return used


def formats(value):
    result = Counter()
    for match in FORMAT.finditer(value):
        item, start = match.group(), match.start()
        # In ordinary copy, "15% climb" is a percentage, not a padded %c.
        if item == "%%" or (start and value[start - 1].isdigit() and item[1:2].isspace()):
            continue
        result[re.sub(r"^%\d+\$", "%", item)] += 1
    return result


def findings(catalog, used):
    result = {"missingInCatalog": sorted(used - catalog.keys()), "unused": sorted(catalog.keys() - used),
              "missingLanguage": [], "placeholderMismatch": [], "longSpanish": []}
    for key, entry in sorted(catalog.items()):
        locales = entry.get("localizations", {})
        def value(lang):
            return locales.get(lang, {}).get("stringUnit", {}).get("value")
        en = value("en") if "en" in locales else key
        es = value("es")
        for lang, text in (("en", en), ("es", es)):
            if not text:
                result["missingLanguage"].append({"key": key, "lang": lang})
        if en is None or es is None:
            continue
        if formats(en) != formats(es):
            result["placeholderMismatch"].append(key)
        # Positional indexes are formatting metadata rather than visible copy.
        en_length = len(re.sub(r"%\d+\$", "%", en))
        es_length = len(re.sub(r"%\d+\$", "%", es))
        if es_length >= 20 and es_length > 1.6 * en_length:
            result["longSpanish"].append(key)
    return result


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--catalog", required=True, type=Path)
    args.add_argument("--sources", required=True, type=Path, action="append")
    args.add_argument("--json", type=Path)
    opt = args.parse_args()
    report = findings(json.loads(opt.catalog.read_text(encoding="utf-8"))["strings"], used_keys(opt.sources))
    for category, rows in report.items():
        print(f"{category} ({len(rows)})")
        for item in rows:
            print("  ", item)
    if opt.json:
        opt.json.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return int(any(report[key] for key in ("missingInCatalog", "missingLanguage", "placeholderMismatch")))


if __name__ == "__main__":
    raise SystemExit(main())
