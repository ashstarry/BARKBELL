# SPDX-License-Identifier: AGPL-3.0-only
"""TASK-013 acceptance for the voice split, on the delivered recordings (read-only; output goes to a temp folder).

Run from anywhere: `python3 -m unittest discover -s ios/tools/content -p 'test_*.py' -v`.
"""
import json
import random
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sync_content as sync  # noqa: E402

ROOT = Path(__file__).resolve().parents[3]
PRODUCTION = ROOT / "assets/production"


class VoiceSplitTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lines = sync.read_lines(PRODUCTION)
        cls.clips = sync.recordings(PRODUCTION)
        audio = PRODUCTION / "content/audio"
        cls.sizes = {clip["file"]: (audio / clip["file"]).stat().st_size for clip in cls.clips}
        cls.starter, cls.packs, cls.dropped = sync.choose_starter(cls.clips, cls.lines, cls.sizes)
        cls.temp = tempfile.TemporaryDirectory()
        out = Path(cls.temp.name)
        cls.content, cls.pack_root = out / "Content", out / "VoicePacks"
        cls.table = sync.split_voice(PRODUCTION, cls.content, cls.pack_root, quiet=True)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def cell(self, file):
        clip = next(c for c in self.clips if c["file"] == file)
        line = self.lines[clip["id"]]
        return clip["coach"], clip["lang"], line["tier"], line["scenario"]

    def testStarterHasEveryCoachLanguageTier(self):
        limits = dict(sync.STARTER)
        for scenario, count in self.dropped:
            limits[scenario] = count - 1
        wanted = {s for s, n in limits.items() if n > 0} | set(sync.AUDITIONS)
        present = {}
        for clip in self.clips:
            line = self.lines[clip["id"]]
            if line["scenario"] in wanted:
                present.setdefault(clip["coach"], set()).add(line["scenario"])
        covered = {}
        for file in self.starter:
            covered.setdefault(self.cell(file), 0)
            covered[self.cell(file)] += 1
        cells = 0
        for coach in sync.COACHES:
            for lang in sync.LANGUAGES:
                for tier in sync.TIERS:
                    cells += 1
                    for scenario in sorted(present.get(coach, ())):
                        with self.subTest(coach=coach, lang=lang, tier=tier, scenario=scenario):
                            self.assertGreater(covered.get((coach, lang, tier, scenario), 0), 0)
                    # Two cries when the second one was not given up for the budget.
                    if ("cry", 2) not in self.dropped and "cry" in present.get(coach, ()):
                        ids = {next(c["id"] for c in self.clips if c["file"] == f) for f in self.starter
                               if self.cell(f) == (coach, lang, tier, "cry")}
                        self.assertEqual(len(ids), 2, (coach, lang, tier))
        self.assertEqual(cells, 24)

    def testStarterWithinBudget(self):
        total = sum(self.sizes[f] for f in self.starter)
        self.assertLessEqual(total, sync.BUDGET)
        self.assertEqual(self.table["starter"]["bytes"], total)
        on_disk = sum(p.stat().st_size for p in (self.content / "starter").rglob("*.m4a"))
        self.assertEqual(on_disk, total)
        # Over the budget the split fails instead of shipping a bigger starter.
        original = sync.BUDGET
        try:
            sync.BUDGET = 1_000
            with self.assertRaises(SystemExit):
                sync.choose_starter(self.clips, self.lines, self.sizes)
        finally:
            sync.BUDGET = original

    def testPacksAndStarterAreDisjointAndCoverEverything(self):
        starter = set(self.starter)
        in_packs = [f for files in self.packs.values() for f in files]
        self.assertEqual(len(in_packs), len(set(in_packs)))
        self.assertFalse(starter & set(in_packs))
        self.assertEqual(starter | set(in_packs), {c["file"] for c in self.clips})
        for (coach, lang), files in self.packs.items():
            self.assertTrue(all(f.startswith(f"{coach}/{lang}/") for f in files), (coach, lang))
        # On disk: every clip exactly once, in the starter or in its own pack folder, and the index matches.
        disk_starter = {str(p.relative_to(self.content / "starter")) for p in (self.content / "starter").rglob("*.m4a")}
        self.assertEqual(disk_starter, starter)
        self.assertEqual(sorted(p.name for p in self.pack_root.iterdir()),
                         sorted(f"{c}-{l}" for c in sync.COACHES for l in sync.LANGUAGES))
        for entry in self.table["packs"]:
            folder = self.pack_root / entry["folder"]
            disk = {p.name: p.stat().st_size for p in folder.iterdir()}
            self.assertEqual(disk, {f["name"]: f["bytes"] for f in entry["files"]})
            self.assertEqual(entry["bytes"], sum(disk.values()))
            self.assertEqual(entry["tag"], f"voice-{entry['coach']}-{entry['language']}")
        self.assertFalse((self.content / "audio").exists())

    def testSplitIsDeterministic(self):
        shuffled = list(self.clips)
        random.Random(13).shuffle(shuffled)
        self.assertEqual(sync.choose_starter(shuffled, self.lines, self.sizes),
                         (self.starter, self.packs, self.dropped))
        first = (self.content / "voice-packs.json").read_bytes()
        with tempfile.TemporaryDirectory() as other:
            out = Path(other)
            sync.split_voice(PRODUCTION, out / "Content", out / "VoicePacks", quiet=True)
            self.assertEqual((out / "Content/voice-packs.json").read_bytes(), first)
            listing = lambda root: sorted(str(p.relative_to(root)) for p in root.rglob("*"))
            self.assertEqual(listing(out / "VoicePacks"), listing(self.pack_root))
            self.assertEqual(listing(out / "Content"), listing(self.content))
        # A second run over its own output changes nothing.
        sync.split_voice(PRODUCTION, self.content, self.pack_root, quiet=True)
        self.assertEqual((self.content / "voice-packs.json").read_bytes(), first)
        self.assertEqual(json.loads(first)["version"], 1)


class ChatterContentTests(unittest.TestCase):
    """TASK-033: the chatter lines join the line packs; every rest-chatter and set-talk clip lands in its voice pack."""

    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        out = Path(cls.temp.name)
        cls.content, cls.pack_root = out / "Content", out / "VoicePacks"
        sync.sync_notifications_and_lines(PRODUCTION, cls.content)
        cls.table = sync.split_voice(PRODUCTION, cls.content, cls.pack_root, quiet=True)
        cls.packs = {coach: json.loads((cls.content / "line-packs" / f"season1-{coach}.json").read_text(encoding="utf-8"))
                     for coach in sync.COACHES}
        cls.chatter = json.loads((PRODUCTION / "copy/pending/chatter-lines.json").read_text(encoding="utf-8"))["lines"]
        cls.clips = sync.recordings(PRODUCTION)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def testChatterLinesJoinTheirCoachsPack(self):
        self.assertEqual(len(self.chatter), 352)
        for coach in sync.COACHES:
            ids = {line["id"] for line in self.packs[coach]["lines"]}
            wanted = {line["id"] for line in self.chatter if line["coach"] == coach}
            self.assertEqual(len(wanted), 88, coach)
            self.assertLessEqual(wanted, ids, coach)
            # No id twice in a pack.
            self.assertEqual(len(ids), len(self.packs[coach]["lines"]), coach)

    def testEveryChatterLineCarriesItsClip(self):
        longest = {}
        for clip in self.clips:
            longest[clip["id"]] = max(longest.get(clip["id"], 0), clip["seconds"])
        counted = {}
        for coach in sync.COACHES:
            for line in self.packs[coach]["lines"]:
                if line["scenario"] not in ("ambient", "hype", "cue"):
                    continue
                counted[line["scenario"]] = counted.get(line["scenario"], 0) + 1
                with self.subTest(line=line["id"]):
                    self.assertEqual(line.get("audioStem"), line["id"])
                    self.assertEqual(line.get("audioSeconds"), longest[line["id"]])
        self.assertEqual(counted, {"ambient": 320, "hype": 192, "cue": 160})

    def testAnyTierCuesShipAsChillSharedWithEveryTier(self):
        cues = [line for coach in sync.COACHES for line in self.packs[coach]["lines"] if line["scenario"] == "cue"]
        self.assertEqual(len(cues), 160)
        families = {}
        for line in cues:
            self.assertEqual(line["tier"], "chill", line["id"])
            self.assertIn("shareDown", line["tags"], line["id"])
            self.assertIn("reviewed", line["tags"], line["id"])
            coach, tier, scenario, family, number = line["id"].split(".")
            self.assertEqual((tier, scenario), ("any", "cue"))
            families[(coach, family)] = families.get((coach, family), 0) + 1
        self.assertEqual(set(f for _, f in families), set(sync.CUE_FAMILIES))
        self.assertTrue(all(n == 5 for n in families.values()), families)
        # Hype keeps its tiers.
        hype = [line for coach in sync.COACHES for line in self.packs[coach]["lines"] if line["scenario"] == "hype"]
        self.assertEqual(sorted({line["tier"] for line in hype}), ["chill", "drill", "savage"])
        self.assertFalse(any("shareDown" in line["tags"] for line in hype))
        # Only well-formed cue ids may say `any`.
        base = dict(self.chatter[-1])
        for bad in ("mack.any.cue.lunge.001", "mack.any.hype.squat.001", "roxie.any.cue.squat.001"):
            with self.assertRaises(ValueError, msg=bad):
                sync.shipped(dict(base, id=bad, coach="mack"))
        with self.assertRaises(ValueError):
            sync.shipped(dict(base, scenario="hype"))

    def testEveryChatterClipLandsInItsVoicePack(self):
        chatter = [c for c in self.clips if c["id"].split(".")[2] in ("ambient", "hype", "cue")]
        self.assertEqual(len(chatter), 1350)
        starter = {str(p.relative_to(self.content / "starter")) for p in (self.content / "starter").rglob("*.m4a")}
        entries = {entry["folder"]: {f["name"] for f in entry["files"]} for entry in self.table["packs"]}
        for clip in chatter:
            with self.subTest(file=clip["file"]):
                self.assertNotIn(clip["file"], starter)
                folder = f"{clip['coach']}-{clip['lang']}"
                name = Path(clip["file"]).name
                self.assertIn(name, entries[folder])
                self.assertTrue((self.pack_root / folder / name).is_file())


class MusicSyncTests(unittest.TestCase):
    """2026-11-29: the workout music is copied by its manifest, checked, and nothing else stays in Content/music."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        self.production, self.content = root / "production", root / "Content"
        self.music = self.production / "content/music"
        self.music.mkdir(parents=True)
        (self.music / "track_a.m4a").write_bytes(b"a" * 64)

    def tearDown(self):
        self.temp.cleanup()

    def manifest(self, entries):
        (self.music / "manifest.json").write_text(json.dumps(entries), encoding="utf-8")

    def testListedTracksAreCopiedAndStaleOnesRemoved(self):
        stale = self.content / "music/old.m4a"
        stale.parent.mkdir(parents=True)
        stale.write_bytes(b"old")
        self.manifest([{"file": "track_a.m4a", "sha256": sync.sha256(self.music / "track_a.m4a")}])
        self.assertEqual(sync.sync_music(self.production, self.content), ["track_a.m4a"])
        self.assertEqual((self.content / "music/track_a.m4a").read_bytes(), b"a" * 64)
        self.assertFalse(stale.exists())

    def testWrongHashOrPathIsRefused(self):
        self.manifest([{"file": "track_a.m4a", "sha256": "0" * 64}])
        with self.assertRaises(ValueError):
            sync.sync_music(self.production, self.content)
        for bad in ("../x.m4a", "/x.m4a", "track_a.mp3"):
            self.manifest([{"file": bad, "sha256": "0" * 64}])
            with self.assertRaises(ValueError, msg=bad):
                sync.sync_music(self.production, self.content)

    def testNoManifestMeansNoMusic(self):
        self.assertEqual(sync.sync_music(self.production, self.content), [])


if __name__ == "__main__":
    unittest.main()
