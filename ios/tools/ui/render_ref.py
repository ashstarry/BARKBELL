# SPDX-License-Identifier: AGPL-3.0-only
"""Render ONE phone of a BARKBELL HTML prototype as a device-sized reference PNG.

The prototype is never modified: a temporary copy of the page is written with
  * v2.css inlined and its Google Fonts @import removed,
  * @font-face rules that point at the fonts the app bundles (ios/App/Resources/Fonts),
  * the chosen `.iphone` resized to the simulator's logical size and pinned at (0, 0),
  * every other element hidden, animations and transitions off (deterministic),
  * optional text / data substitutions.
Headless Chrome then screenshots the viewport at @3x, so the PNG is exactly the device screen.

Usage (see README.md):
  ios/tools/ui/render-ref prototypes-and-scripts/v2/b1_training.html --phone 2 \
      --screen 09_logger --state rest [--subs subs.json] [--boxes]
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
IOS = Path(__file__).resolve().parents[2]          # .../ios
FONTS = IOS / "App" / "Resources" / "Fonts"
DEVICES = {                                         # logical points, safe-area top / bottom
    "iphone-18-pro": (402, 874, 62, 34),
    "iphone-18-pro-max": (440, 956, 62, 34),
    "iphone-17e": (390, 844, 47, 34),
    "iphone-air": (420, 912, 68, 34),
}

# family, weight (or range), style, file
FACES = [
    ("Anton", "400", "normal", "Anton-Regular.ttf"),
    ("Bangers", "400", "normal", "Bangers-Regular.ttf"),
    ("Barlow Condensed", "400", "normal", "BarlowCondensed-Regular.ttf"),
    ("Barlow Condensed", "500", "normal", "BarlowCondensed-Medium.ttf"),
    ("Barlow Condensed", "600", "normal", "BarlowCondensed-SemiBold.ttf"),
    ("Barlow Condensed", "700", "normal", "BarlowCondensed-Bold.ttf"),
    ("Barlow Condensed", "700", "italic", "BarlowCondensed-BoldItalic.ttf"),
    ("Barlow Condensed", "800", "normal", "BarlowCondensed-ExtraBold.ttf"),
    ("Barlow Condensed", "800", "italic", "BarlowCondensed-ExtraBoldItalic.ttf"),
    ("JetBrains Mono", "100 800", "normal", "JetBrainsMono-Variable.ttf"),
    ("Permanent Marker", "400", "normal", "PermanentMarker-Regular.ttf"),
    ("Special Elite", "400", "normal", "SpecialElite-Regular.ttf"),
]

BOX_JS = r"""
function __bbBoxes(phone, screen) {
  const origin = screen.getBoundingClientRect();
  const out = [];
  const keep = ['fontFamily','fontSize','fontWeight','fontStyle','letterSpacing','lineHeight','textTransform',
    'color','backgroundColor','backgroundImage','borderRadius','boxShadow','transform','opacity','filter',
    'textShadow','webkitTextStroke','padding','clipPath','objectFit','objectPosition','zIndex','position'];
  const defaults = {opacity:'1', filter:'none', transform:'none', boxShadow:'none', textShadow:'none',
    backgroundImage:'none', backgroundColor:'rgba(0, 0, 0, 0)', borderRadius:'0px', clipPath:'none',
    padding:'0px', objectFit:'fill', objectPosition:'50% 50%', zIndex:'auto', position:'static',
    letterSpacing:'normal', textTransform:'none', fontStyle:'normal', webkitTextStroke:'0px rgb(0, 0, 0)'};
  let i = 0;
  for (const el of screen.querySelectorAll('*')) {
    const cs = getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden') continue;
    const r = el.getBoundingClientRect();
    if (r.width === 0 && r.height === 0) continue;
    const own = [...el.childNodes].filter(n => n.nodeType === 3).map(n => n.textContent).join(' ').replace(/\s+/g,' ').trim();
    const st = {};
    const inherited = ['fontFamily','fontSize','fontWeight','fontStyle','letterSpacing','lineHeight','textTransform',
      'color','textShadow','webkitTextStroke'];
    const ps = el.parentElement ? getComputedStyle(el.parentElement) : null;
    for (const k of keep) {
      const v = cs[k];
      if (v === undefined || v === '' ) continue;
      if (inherited.includes(k)) { if (ps && el !== screen.firstElementChild && ps[k] === v) continue; }
      else if (v === defaults[k]) continue;
      st[k] = v;
    }
    if (['use','path','symbol','line','circle','rect','polyline'].includes(el.tagName.toLowerCase())) continue;
    const sides = ['Top','Right','Bottom','Left'].map(s => cs['border'+s+'Width'] !== '0px' ?
      cs['border'+s+'Width']+' '+cs['border'+s+'Style']+' '+cs['border'+s+'Color'] : null);
    if (sides.some(Boolean)) st.border = sides.every(s => s === sides[0]) ? sides[0] : sides.map(s => s || '-').join(' | ');
    const cls = typeof el.className === 'string' ? el.className : (el.getAttribute('class') || '');
    out.push({i: i++, tag: el.tagName.toLowerCase(), cls: cls.trim(), text: own.slice(0, 60),
      x: +(r.left-origin.left).toFixed(1), y: +(r.top-origin.top).toFixed(1), w: +r.width.toFixed(1), h: +r.height.toFixed(1),
      depth: (function(){let d=0,n=el;while(n&&n!==screen){d++;n=n.parentElement;}return d;})(), style: st});
  }
  return out;
}
"""


def expand(text: str) -> str:
    """`{art:NAME}` -> file URI of the image inside ios/App/Resources/Artwork.xcassets/NAME.imageset,
    `{ios}` -> the ios/ folder. Lets a substitution file show the app's own artwork in the reference."""
    def art(m: re.Match) -> str:
        folder = IOS / "App" / "Resources" / "Artwork.xcassets" / f"{m.group(1)}.imageset"
        files = sorted(p for p in folder.glob("*") if p.suffix.lower() in (".png", ".jpg", ".jpeg"))
        if not files:
            sys.exit(f"render_ref: no image in {folder}")
        return files[0].as_uri()
    text = re.sub(r"\{art:([A-Za-z0-9_]+)\}", art, text)
    return text.replace("{ios}", IOS.as_posix())


def face_css() -> str:
    rules = []
    for family, weight, style, file in FACES:
        path = FONTS / file
        if not path.exists():
            continue
        rules.append(
            f"@font-face{{font-family:'{family}';font-weight:{weight};font-style:{style};"
            f"src:url('{path.as_uri()}') format('truetype');font-display:block;}}")
    return "\n".join(rules)


def inline_styles(html: str, base: Path) -> str:
    """Inline local stylesheets and strip remote @imports so no network font is used."""
    def repl(m: re.Match) -> str:
        href = m.group(1)
        if href.startswith(("http:", "https:", "//")):
            return ""
        css = (base / href).read_text(encoding="utf-8")
        css = re.sub(r"@import\s+url\([^)]*\)\s*;?", "", css)
        return f"<style data-from=\"{href}\">\n{css}\n</style>"
    return re.sub(r"<link[^>]+rel=[\"']stylesheet[\"'][^>]*href=[\"']([^\"']+)[\"'][^>]*>", repl, html)


def build_page(src: Path, phone: int, w: int, h: int, safe_top: int | None, chrome: str,
               subs: dict, extra_css: str) -> str:
    html = src.read_text(encoding="utf-8")
    for a, b in subs.get("replace", []):
        if a not in html:
            sys.exit(f"render_ref: replace target not found in HTML: {a[:60]!r}")
        html = html.replace(a, b)
    html = inline_styles(html, src.parent)
    html = re.sub(r"@import\s+url\([^)]*\)\s*;?", "", html)
    iso = [
        f"html,body{{margin:0!important;padding:0!important;width:{w}px!important;height:{h}px!important;"
        "overflow:hidden!important;background:#000!important;}",
        "*,*::before,*::after{animation:none!important;transition:none!important;caret-color:transparent!important;}",
        ".__bb-phone{position:fixed!important;left:0!important;top:0!important;margin:0!important;padding:0!important;"
        f"width:{w}px!important;height:{h}px!important;border-radius:0!important;box-shadow:none!important;"
        "background:none!important;visibility:visible!important;z-index:2147483000!important;}",
        ".__bb-phone > .screen{border-radius:0!important;}",
        ".__bb-phone .interrupt{border-radius:0!important;}",
    ]
    if safe_top is not None:
        iso.append(f".__bb-phone .status{{height:{safe_top}px!important;}}")
    if chrome == "blank":
        iso.append(".__bb-phone .status > *{visibility:hidden!important;} .__bb-phone .homebar{display:none!important;}")
    css = face_css() + "\n" + "\n".join(iso) + "\n" + subs.get("css", "") + "\n" + extra_css
    ops = json.dumps(subs.get("ops", []))
    script = f"""
<script>
{BOX_JS}
(function() {{
  const phones = [...document.querySelectorAll('.iphone')];
  const p = phones[{phone - 1}];
  window.__bbMissing = [];
  if (!p) {{ window.__bbMissing.push('phone {phone}'); return; }}
  document.body.style.visibility = 'hidden';
  p.classList.add('__bb-phone');
  for (const op of {ops}) {{
    const nodes = op.all ? [...p.querySelectorAll(op.sel)] : [p.querySelector(op.sel)].filter(Boolean);
    if (!nodes.length) window.__bbMissing.push(op.sel);
    for (const n of nodes) {{
      if ('text' in op) n.textContent = op.text;
      if ('html' in op) n.innerHTML = op.html;
      if (op.attr) for (const k in op.attr) n.setAttribute(k, op.attr[k]);
      if (op.style) n.style.cssText += ';' + op.style;
      if (op.addClass) n.classList.add(...op.addClass.split(' '));
      if (op.removeClass) n.classList.remove(...op.removeClass.split(' '));
      if (op.before) n.insertAdjacentHTML('beforebegin', op.before);
      if (op.after) n.insertAdjacentHTML('afterend', op.after);
      if (op.remove) n.remove();
    }}
  }}
  window.__bbPhone = p;
}})();
document.fonts.ready.then(() => {{
  const p = window.__bbPhone;
  const s = document.createElement('script'); s.type = 'application/json'; s.id = '__bbboxes';
  s.textContent = JSON.stringify({{missing: window.__bbMissing || [],
    boxes: p ? __bbBoxes(p, p.querySelector('.screen') || p) : []}});
  document.body.appendChild(s);
}});
</script>"""
    base = f"<base href=\"{src.parent.as_uri()}/\">"
    html = re.sub(r"<head>", "<head>" + base, html, count=1)
    html = html.replace("</head>", f"<style id=\"__bb\">{css}</style></head>", 1)
    html = html.replace("</body>", script + "</body>", 1)
    return html


def chrome(args: list[str], profile: str) -> subprocess.CompletedProcess:
    base = [CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--allow-file-access-from-files",
            "--no-first-run", "--no-default-browser-check", "--disable-extensions",
            f"--user-data-dir={profile}", "--virtual-time-budget=6000"]
    return subprocess.run(base + args, capture_output=True, text=True, timeout=180)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("html", type=Path)
    ap.add_argument("--phone", type=int, default=1, help="1-based index of the .iphone in the page")
    ap.add_argument("--screen", required=True, help="screen folder name, e.g. 09_logger")
    ap.add_argument("--state", default="default")
    ap.add_argument("--device", default="iphone-18-pro", choices=sorted(DEVICES))
    ap.add_argument("--size", help="WxH logical points; overrides --device size")
    ap.add_argument("--scale", type=int, default=3)
    ap.add_argument("--safe-top", type=int, help="status area height; default = device safe-area top")
    ap.add_argument("--keep-mockup-status", action="store_true",
                    help="keep the mockup's 48 pt status row instead of the device safe area")
    ap.add_argument("--chrome", choices=["blank", "keep"], default="blank",
                    help="blank hides the mockup's fake status bar / island / home bar (the simulator draws its own)")
    ap.add_argument("--subs", type=Path, help="JSON: {replace:[[a,b]], ops:[{sel,text|html|attr|style|...}], css:''}")
    ap.add_argument("--css", default="", help="extra CSS appended last")
    ap.add_argument("--boxes", action="store_true", help="also write boxes-<state>.json/.txt (geometry + computed styles)")
    ap.add_argument("--out", type=Path)
    a = ap.parse_args()

    w, h, top, _ = DEVICES[a.device]
    if a.size:
        w, h = (int(v) for v in a.size.lower().split("x"))
    safe_top = None if a.keep_mockup_status else (a.safe_top if a.safe_top is not None else top)
    subs = json.loads(expand(a.subs.read_text(encoding="utf-8"))) if a.subs else {}
    out = a.out or IOS / "build" / "ui" / a.screen / f"ref-{a.state}.png"
    out.parent.mkdir(parents=True, exist_ok=True)

    tmp = Path(tempfile.mkdtemp(prefix="bb-ref-"))
    try:
        page = tmp / "page.html"
        page.write_text(build_page(a.html.resolve(), a.phone, w, h, safe_top, a.chrome, subs, a.css), encoding="utf-8")
        shot = tmp / "shot.png"
        r = chrome([f"--force-device-scale-factor={a.scale}", f"--window-size={w},{h}",
                    f"--screenshot={shot}", page.as_uri()], str(tmp / "profile"))
        if not shot.exists():
            sys.exit("render_ref: Chrome produced no screenshot\n" + r.stderr[-2000:])
        shutil.copyfile(shot, out)
        print(out)
        r = chrome([f"--window-size={w},{h}", "--dump-dom", page.as_uri()], str(tmp / "profile"))
        m = re.search(r'<script type="application/json" id="__bbboxes">(.*?)</script>', r.stdout, re.S)
        if not m:
            sys.exit("render_ref: could not read the rendered page back")
        dump = json.loads(m.group(1))
        if dump["missing"]:
            sys.exit("render_ref: not found in the page: " + ", ".join(dump["missing"]))
        if a.boxes:
            boxes = dump["boxes"]
            (out.parent / f"boxes-{a.state}.json").write_text(json.dumps(boxes, indent=1), encoding="utf-8")
            lines = []
            for b in boxes:
                st = "; ".join(f"{k}={v}" for k, v in b["style"].items())
                label = b["tag"] + ("." + b["cls"].replace(" ", ".") if b["cls"] else "")
                txt = f' "{b["text"]}"' if b["text"] else ""
                lines.append(f'{"  " * (b["depth"] - 1)}{label}{txt}  [{b["x"]},{b["y"]} {b["w"]}x{b["h"]}]  {st}')
            (out.parent / f"boxes-{a.state}.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
            print(out.parent / f"boxes-{a.state}.txt")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
