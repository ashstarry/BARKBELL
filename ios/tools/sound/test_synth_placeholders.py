# SPDX-License-Identifier: AGPL-3.0-only
"""Tests for synth_placeholders.py: python3 -m unittest discover -s ios/tools/sound (macOS, needs afconvert)."""
import contextlib
import io
import json
import re
import tempfile
import unittest
from pathlib import Path

import synth_placeholders as synth

SWIFT = Path(__file__).resolve().parents[2] / "App" / "Services" / "Sound" / "SoundEffect.swift"


def run(*args):
    with contextlib.redirect_stdout(io.StringIO()):
        return synth.main([str(a) for a in args])


class StandInTests(unittest.TestCase):
    def test_names_and_lengths_match_the_app(self):
        source = SWIFT.read_text().split("enum SoundEffect")[1].split("enum MomentHaptic")[0]
        cases = dict(re.findall(r'case (\w+) = "(\w+)"', source))
        plain = re.findall(r"^    case (\w+)$", source, re.M)
        names = set(cases.values()) | set(plain)
        self.assertEqual(names, set(synth.LENGTHS))
        body = source.split("var nominalLength")[1].split("var maxCopies")[0]
        lengths = dict(re.findall(r"case \.(\w+): ([0-9.]+)", body))
        self.assertEqual(len(lengths), len(synth.LENGTHS))
        for swift_case, seconds in lengths.items():
            name = cases.get(swift_case, swift_case)
            self.assertAlmostEqual(synth.LENGTHS[name], float(seconds), msg=name)

    def test_writes_marks_and_never_overwrites_a_real_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            self.assertEqual(run("--out", folder, "--only", "score_tick", "set_log"), 0)
            sidecar = json.loads((folder / "standins.json").read_text())
            self.assertEqual(set(sidecar["files"]), {"score_tick.caf", "set_log.caf"})
            seconds, peak, clipped, channels, rate = synth.measure(folder / "set_log.caf")
            self.assertAlmostEqual(seconds, 0.2, places=3)
            self.assertAlmostEqual(peak, -3.0, delta=0.1)
            self.assertEqual((clipped, channels, rate), (0, 1, 44100))

            # The real sound arrives under the same name: kept, and no longer listed as a stand-in.
            real = (folder / "score_tick.caf").read_bytes()
            (folder / "set_log.caf").write_bytes(real)
            self.assertEqual(run("--out", folder, "--only", "score_tick", "set_log"), 0)
            self.assertEqual((folder / "set_log.caf").read_bytes(), real)
            sidecar = json.loads((folder / "standins.json").read_text())
            self.assertEqual(set(sidecar["files"]), {"score_tick.caf"})

            # A file that was never the script's is kept too; --force replaces it.
            (folder / "stamp.caf").write_bytes(b"real sound")
            run("--out", folder, "--only", "stamp")
            self.assertEqual((folder / "stamp.caf").read_bytes(), b"real sound")
            run("--out", folder, "--only", "stamp", "--force")
            self.assertNotEqual((folder / "stamp.caf").read_bytes(), b"real sound")
            self.assertIn("stamp.caf", json.loads((folder / "standins.json").read_text())["files"])

    def test_output_is_deterministic(self):
        self.assertEqual(synth.render("card_flip"), synth.render("card_flip"))


if __name__ == "__main__":
    unittest.main()
