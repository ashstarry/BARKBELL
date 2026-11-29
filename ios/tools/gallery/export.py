# SPDX-License-Identifier: AGPL-3.0-only
"""Assemble exported XCTest attachments into a four-way fixture gallery."""
import html
import json
from pathlib import Path
import subprocess
import sys

def fingerprint(data):
    h = 14695981039346656037
    for b in data[::max(1,len(data)//2048)]:
        h = ((h ^ b) * 1099511628211) & ((1 << 64)-1)
    return f"{len(data)}-{h}"

def assemble(exports, output, listing):
    names = listing.read_text().splitlines()
    output.mkdir(parents=True,exist_ok=True)
    # Xcode treats the last component of "en/default/cards.detail" as an extension
    # in its suggested name. Export by test ID, retaining the actual PNG content type.
    for size in ("Default", "Large"):
        for language in ("English","Spanish"):
            destination = exports/size/language
            if len(list(destination.glob("*.png"))) != len(names):
                subprocess.run(["xcrun","xcresulttool","export","attachments","--path",
                                str(exports.parent/(size+".xcresult")),"--test-id",
                                f"FixtureGalleryTests/test{language}{size}()","--output-path",str(destination)],check=True)
    photos = {fingerprint(p.read_bytes()):p for p in exports.rglob("*.png")}
    records = {}
    for path in exports.rglob("*.json"):
        if path.name == "manifest.json":
            continue
        data = json.loads(path.read_text())
        if isinstance(data,dict) and "fingerprint" in data:
            records[data["lang"],data["size"],data["fixture"]] = data
    jobs = []
    issues = []
    sections = []
    for name in names:
        figures = []
        descriptions = []
        for lang in ("en","es"):
            for size in ("default","large"):
                record = records[lang,size,name]
                rel = Path(lang,size,name+".png")
                dest = output/rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                original = photos[record["fingerprint"]]
                jobs.append([str(original),str(dest)])
                if original.stat().st_size <= 20000:
                    raise ValueError(f"Undersized screenshot: {rel}")
                figures.append(f'<figure><figcaption>{lang} · {size}</figcaption><a href="{rel}"><img loading="lazy" src="{rel}" alt="{html.escape(name)}"></a></figure>')
                for issue in record["issues"]:
                    issues.append(issue)
                    descriptions.append("<li>"+html.escape(f'{lang} · {size} · {issue["type"]} · {issue["element"]} · {issue["description"]}')+"</li>")
        sections.append("<section><h2>"+html.escape(name)+"</h2><div>"+''.join(figures)+"</div><ul>"+''.join(descriptions)+"</ul></section>")
    encoder = exports.parent/"progressive-png"
    mapping = exports.parent/"png-jobs.json"
    mapping.write_text(json.dumps(jobs))
    subprocess.run(["xcrun","swiftc","-O",str(Path(__file__).with_name("ProgressivePNG.swift")),"-o",str(encoder)],check=True)
    subprocess.run([str(encoder),str(mapping)],check=True)
    (output/"audit.json").write_text(json.dumps(issues,indent=2,ensure_ascii=False)+"\n")
    (output/"index.html").write_text('<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>BARKBELL fixture audit</title><style>body{font:16px system-ui;margin:2rem;background:#181818;color:#fafafa}section{margin-block:2rem;border-top:1px solid #666}section>div{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:1rem}figure{margin:0}img{width:100%}li{margin:.35em 0}</style><h1>BARKBELL fixture audit</h1>'+''.join(sections)+'</html>\n')
    print(f"{len(names)} fixtures, {4*len(names)} screenshots, {len(issues)} findings")

if __name__ == "__main__":
    assemble(*(Path(s) for s in sys.argv[1:]))
