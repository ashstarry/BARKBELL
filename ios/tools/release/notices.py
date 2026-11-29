# SPDX-License-Identifier: AGPL-3.0-only
"""Build the bundled acknowledgements from the licences delivered with the source and fonts."""
from fnmatch import fnmatchcase
from pathlib import Path
import re

SOURCE_URL = "https://github.com/ashstarry/BARKBELL"
IOS = Path(__file__).resolve().parents[2]
LICENSES = IOS/"App/Resources/Fonts/Licenses"
OUTPUT = IOS/"App/Resources/Notices/NOTICES.md"

def notices():
    rows = re.findall(r"^\| ([^|]+?) \| ([^|]+?) \| ([^|]+?) \(([^()]+\.txt)\) \|$", (LICENSES/"README.md").read_text(), re.M)
    fonts = [p for folder in (IOS/"App/Resources/Fonts",IOS/"Widgets/Fonts") for p in sorted(folder.rglob("*"))
             if p.is_file() and p.suffix.lower() in (".ttf",".otf")]
    groups = {}
    for path in fonts:
        matches = [(family,label,license_file) for family,pattern,label,license_file in rows if fnmatchcase(path.name,pattern)]
        if len(matches)!=1:
            raise ValueError(f"{path}: expected exactly one licence entry, found {len(matches)}")
        groups.setdefault(matches[0],[]).append(path)
    parts = ["# Third-party notices", "BARKBELL source: "+SOURCE_URL, "## openGym",
             "Copyright © 2026 Duarte Santos. [openGym source](https://github.com/DuarteSantos8/openGym). AGPL-3.0.",
             # openGym's own additional permission (its NOTICE.md, "App store exception"), kept with the code it covers.
             "### App store exception (from openGym's NOTICE.md)",
             "As an additional permission under section 7 of the AGPL v3.0, the copyright holder permits "
             "distribution of the openGym mobile application through app store platforms (such as the "
             "Apple App Store and Google Play) whose terms of service would otherwise be incompatible "
             "with the AGPL, provided the corresponding source code remains available under the AGPL at "
             "the project repository. This permission applies to the distribution channel only and does "
             "not otherwise limit the license.",
             (IOS/"Packages/OpenGymCore/LICENSE").read_text().rstrip(),"## ExerciseDB text",
             (IOS/"Packages/OpenGymCore/Sources/OpenGymCore/Resources/ExerciseTextNotice.txt").read_text().rstrip(),
             "## Fonts","[Font source](https://github.com/google/fonts)"]
    for (family,label,license_file),paths in sorted(groups.items()):
        parts += ["### "+family, label,"\n".join("- "+str(p.relative_to(IOS)) for p in paths),(LICENSES/license_file).read_text().rstrip()]
    return "\n\n".join(parts)+"\n"

if __name__ == "__main__":
    try:
        text = notices()
        OUTPUT.parent.mkdir(parents=True,exist_ok=True)
        if not OUTPUT.exists() or OUTPUT.read_text()!=text: OUTPUT.write_text(text)
        print("Verified font licences and generated", OUTPUT.relative_to(IOS))
    except (OSError, ValueError) as error:
        raise SystemExit(str(error))
