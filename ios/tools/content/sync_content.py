# SPDX-License-Identifier: AGPL-3.0-only
"""Sync accepted bilingual material from the checkout root. Source assets stay read-only.

Run from the checkout root: `python3 ios/tools/content/sync_content.py`.

Output (TASK-013, docs/02 §5.38):
  ios/App/Resources/Content/            bundled with the app (one folder reference)
    line-packs/season1-<coach>.json     every line's words
    notify/<coach>.<key>.<take>.<lang>.caf
    starter/<coach>/<lang>/<id>.<lang>[.male|.female].m4a   the built-in starter voice
                                        (TASK-033: rest chatter `ambient` and set talk `hype` / `cue` live only in the
                                        full packs below)
    voice-packs.json                    index of the starter set and the eight full packs (the app verifies with it)
    music/<track>.m4a                   the workout music (2026-11-29), from assets/production/content/music
  ios/App/Resources/VoicePacks/<coach>-<lang>/<id>.<lang>[...].m4a
                                        the eight full packs, On-Demand Resources tag `voice-<coach>-<lang>`

The packs live outside Content/ because Content is one folder reference and a folder reference cannot leave a
subfolder out; each pack folder is its own tagged folder reference in project.yml.
"""
import hashlib
import json
import shutil
from pathlib import Path

PRODUCTION = Path("assets/production")
CONTENT = Path("ios/App/Resources/Content")
PACKS = Path("ios/App/Resources/VoicePacks")

COACHES = ("mack", "roxie", "rocco", "vera")
LANGUAGES = ("en", "es")
TIERS = ("chill", "drill", "savage")
# Every clip of these scenarios is built in (the coach auditions).
AUDITIONS = ("portrait", "hired")
# The first clips by line id of these scenarios, per coach × language × tier.
STARTER = (("cry", 2), ("start", 1), ("onTime", 1), ("over30", 1), ("record", 1), ("finish", 1), ("pack", 1),
           ("lowSleep", 1), ("abandon", 1))
# Over budget: drop these, in this order, until the starter fits ("cry #2" = the second cry).
DROP_ORDER = (("pack", 1), ("abandon", 1), ("cry", 2))
BUDGET = 16_000_000  # bytes ("16 MB", decimal as the App Store and the Settings rows count)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


# TASK-033: the set-talk cue families (`<coach>.any.cue.<family>.<nnn>`), as `CueFamily` in the coach director.
CUE_FAMILIES = ("squat", "hinge", "press", "overhead", "row", "pulldown", "core", "isolation")
# The accepted lines the app ships beside the delivered packs: the low-sleep lines and (TASK-033) the chatter lines
# (`hype`: set talk by tier; `cue`: set talk for every tier, by cue family).
PENDING = ("copy/pending/low-sleep-lines.json", "copy/pending/chatter-lines.json")


def shipped(line):
    """The line as the app's packs carry it. A `tier: any` line (TASK-033: the cues, the same at every tier) is written
    as a Chill line shared with the higher tiers (`shareDown`): the director's existing rule for a line authored at a
    gentler tier that joins the higher decks. Its id, and so its clips, keep the `any`."""
    if line.get("tier") != "any":
        return line
    if line["scenario"] != "cue":
        raise ValueError(f"tier any is only for cue lines: {line['id']}")
    parts = line["id"].split(".")
    if len(parts) != 5 or parts[0] != line["coach"] or parts[1:3] != ["any", "cue"] or parts[3] not in CUE_FAMILIES:
        raise ValueError(f"cue line id is not <coach>.any.cue.<family>.<nnn>: {line['id']}")
    out = dict(line, tier="chill")
    out["tags"] = list(line["tags"]) + ([] if "shareDown" in line["tags"] else ["shareDown"])
    return out


def pending_lines(production):
    """Every pending line the app ships, in file order, as `shipped` writes it."""
    return [shipped(line) for name in PENDING for line in load(production / name)["lines"]]


def read_lines(production):
    """Line id -> line (the delivered packs plus the pending lines the app also ships)."""
    lines = {}
    for coach in COACHES:
        for line in load(production / "content/line-packs" / f"season1-{coach}.json")["lines"]:
            lines[line["id"]] = line
    for line in pending_lines(production):
        if line["id"] in lines:
            raise ValueError(f"Pending line {line['id']} is already in a delivered pack")
        lines[line["id"]] = line
    return lines


def recordings(production):
    """The voice clips of the manifest (notification sounds excluded), with validated paths."""
    clips = []
    for clip in load(production / "content/audio/manifest.json"):
        relative = Path(clip["file"])
        if relative.is_absolute() or ".." in relative.parts:
            raise ValueError(f"Invalid audio path: {relative}")
        if "notification_take" not in clip:
            clips.append(clip)
    return clips


def plan_split(clips, lines, drop=()):
    """Choose the starter set. Pure and independent of the manifest's order.

    `clips` are manifest rows, `lines` the line table, `drop` the (scenario, count) rules given up for the budget
    (the scenario then keeps count - 1 clips). Returns (starter files, {(coach, lang): pack files}), files sorted.
    """
    by_cell = {}
    for clip in clips:
        line = lines[clip["id"]]
        if line["coach"] != clip["coach"] or not clip["file"].startswith(f"{clip['coach']}/{clip['lang']}/"):
            raise ValueError(f"Clip {clip['file']} is filed under another coach or language")
        by_cell.setdefault((clip["coach"], clip["lang"], line["tier"], line["scenario"]), {}) \
            .setdefault(clip["id"], []).append(clip["file"])
    limits = dict(STARTER)
    for scenario, count in drop:
        limits[scenario] = min(limits.get(scenario, 0), count - 1)
    starter = set()
    for (coach, lang, tier, scenario), ids in by_cell.items():
        chosen = sorted(ids) if scenario in AUDITIONS else sorted(ids)[:limits.get(scenario, 0)]
        for ident in chosen:
            # A line with gendered takes keeps every take of the chosen id.
            starter.update(ids[ident])
    packs = {(coach, lang): [] for coach in COACHES for lang in LANGUAGES}
    for clip in clips:
        if clip["file"] not in starter:
            packs[(clip["coach"], clip["lang"])].append(clip["file"])
    return sorted(starter), {key: sorted(files) for key, files in packs.items()}


def choose_starter(clips, lines, sizes):
    """The starter within the budget, giving up DROP_ORDER rules one at a time. Returns (starter, packs, dropped)."""
    dropped = []
    while True:
        starter, packs = plan_split(clips, lines, dropped)
        total = sum(sizes[f] for f in starter)
        if total <= BUDGET:
            return starter, packs, dropped
        if len(dropped) == len(DROP_ORDER):
            raise SystemExit(f"Starter voice is {total} bytes, over the {BUDGET}-byte budget after every drop")
        dropped.append(DROP_ORDER[len(dropped)])


def index(starter, packs, sizes, dropped):
    """The bundled voice-packs.json: what the app shows and verifies a delivered pack against."""
    return {
        "version": 1,
        "budget": BUDGET,
        "starter": {
            "bytes": sum(sizes[f] for f in starter),
            "files": len(starter),
            "dropped": [f"{scenario} #{count}" for scenario, count in dropped],
        },
        "packs": [
            {
                "tag": f"voice-{coach}-{lang}",
                "coach": coach,
                "language": lang,
                "folder": f"{coach}-{lang}",
                "bytes": sum(sizes[f] for f in packs[(coach, lang)]),
                "files": [{"name": Path(f).name, "bytes": sizes[f]} for f in packs[(coach, lang)]],
            }
            for coach in COACHES for lang in LANGUAGES
        ],
    }


def copy_tree(pairs, root):
    """Make `root` hold exactly `pairs` (path relative to root -> source): copy what differs, remove everything else."""
    wanted = {root / rel for rel in pairs}
    for rel, source in pairs.items():
        destination = root / rel
        if destination.is_file() and destination.stat().st_size == source.stat().st_size \
                and sha256(destination) == sha256(source):
            continue
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, destination)
    if root.exists():
        for path in sorted(root.rglob("*"), reverse=True):
            if path.is_file() and path not in wanted:
                path.unlink()
            elif path.is_dir() and not any(path.iterdir()):
                path.rmdir()


def split_voice(production=PRODUCTION, content=CONTENT, packs_root=PACKS, quiet=False):
    """Write the starter set, the eight packs and the index; remove the old all-in-one Content/audio folder."""
    audio = production / "content/audio"
    lines = read_lines(production)
    clips = recordings(production)
    sizes = {}
    for clip in clips:
        source = audio / clip["file"]
        if sha256(source) != clip["sha256"]:
            raise ValueError(f"Recording differs from manifest: {clip['file']}")
        sizes[clip["file"]] = source.stat().st_size
    starter, packs, dropped = choose_starter(clips, lines, sizes)
    copy_tree({Path(f): audio / f for f in starter}, content / "starter")
    copy_tree({Path(f"{coach}-{lang}") / Path(f).name: audio / f
               for (coach, lang), files in packs.items() for f in files}, packs_root)
    legacy = content / "audio"
    if legacy.exists():
        shutil.rmtree(legacy)
    table = index(starter, packs, sizes, dropped)
    content.mkdir(parents=True, exist_ok=True)
    (content / "voice-packs.json").write_text(json.dumps(table, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    if not quiet:
        mb = lambda n: f"{n / 1_000_000:.2f} MB"
        print(f"starter: {len(starter)} clips, {mb(table['starter']['bytes'])} (budget {mb(BUDGET)})"
              + (f"; dropped {', '.join(table['starter']['dropped'])}" if dropped else "; nothing dropped"))
        for pack in table["packs"]:
            print(f"pack {pack['tag']}: {len(pack['files'])} clips, {mb(pack['bytes'])}")
    return table


def sync_notifications_and_lines(production=PRODUCTION, content=CONTENT):
    """The notification sounds (flat CAF) and the line packs with each line's measured voice length."""
    pending = pending_lines(production)
    recordings_root = production / "content/audio"
    longest = {}
    for clip in load(recordings_root / "manifest.json"):
        relative = Path(clip["file"])
        if relative.is_absolute() or ".." in relative.parts:
            raise ValueError(f"Invalid audio path: {relative}")
        if "notification_take" not in clip:
            ident = clip["id"]
            longest[ident] = max(longest.get(ident, 0), clip["seconds"])
            continue
        key = clip["id"].removeprefix("notify.")
        name = f"{clip['coach']}.{key}.{clip['notification_take']}.{clip['lang']}.caf"
        destination = content / "notify" / name
        if destination.is_file() and sha256(destination) == clip["sha256"]:
            continue
        source = recordings_root / relative
        if sha256(source) != clip["sha256"]:
            raise ValueError(f"Recording differs from manifest: {relative}")
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, destination)
    for coach in COACHES:
        file = Path("line-packs") / f"season1-{coach}.json"
        pack = load(production / "content" / file)
        pack["lines"].extend(line for line in pending if line["coach"] == coach)
        for line in pack["lines"]:
            ident = line["id"]
            if ident in longest:
                line.update(audioStem=ident, audioSeconds=longest[ident])
            else:
                line.pop("audioStem", None)
                line.pop("audioSeconds", None)
        dest = content / file
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(json.dumps(pack, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def sync_music(production=PRODUCTION, content=CONTENT):
    """2026-11-29: the workout music. `assets/production/content/music/manifest.json` lists the app's tracks (file,
    sha256, seconds, loudness, how each was made); every listed file is checked and copied to `Content/music/`, and
    nothing else stays there. The app plays what that folder holds (`WorkoutMusic.tracks`)."""
    music = production / "content/music"
    manifest = music / "manifest.json"
    tracks = load(manifest) if manifest.is_file() else []
    pairs = {}
    for track in tracks:
        relative = Path(track["file"])
        if relative.is_absolute() or ".." in relative.parts or relative.suffix != ".m4a":
            raise ValueError(f"Invalid music path: {relative}")
        source = music / relative
        if sha256(source) != track["sha256"]:
            raise ValueError(f"Music differs from manifest: {relative}")
        pairs[Path(relative.name)] = source
    copy_tree(pairs, content / "music")
    return sorted(str(path) for path in pairs)


def sync():
    sync_notifications_and_lines()
    split_voice()
    sync_music()


if __name__ == "__main__":
    sync()  # over budget: SystemExit prints the reason and exits 1
