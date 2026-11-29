# SPDX-License-Identifier: AGPL-3.0-only
"""Compare the shipped Swift source closures to each target's required-reason API declarations."""
from pathlib import Path
import plistlib
import re

IOS = Path(__file__).resolve().parents[2]
PREFIX = "NSPrivacyAccessedAPICategory"
FAMILIES = {
    "UserDefaults": r"\b(UserDefaults|NSUserDefaults|AppStorage)\b",
    "FileTimestamp": r"\b(creationDate(?:Key)?|contentModificationDate(?:Key)?|modificationDate|fileModificationDate|fileCreationDate|NSFile(?:Modification|Creation)Date|NSURL(?:Creation|ContentModification)DateKey|st_(?:a|m|c|birth)time(?:spec)?|(?:f)?getattrlist(?:at|bulk)?)\b|\b(?:f|l)?stat(?:64|at)?\s*\([^;{}]{1,240}?,\s*&\w+",
    "SystemBootTime": r"\b(systemUptime|mach_absolute_time|kern_boot_time)\b",
    "DiskSpace": r"\b(volume(?:Available|Total)Capacity(?:ForImportantUsage|ForOpportunisticUsage)?(?:Key)?|NSURLVolume(?:Available|Total)Capacity(?:ForImportantUsage|ForOpportunisticUsage)?Key|NSFileSystem(?:Free)?Size|systemFreeSize|systemSize|(?:f)?statv?fs(?:64)?|getfsstat(?:64)?|getmntinfo(?:64)?|ATTR_VOL_(?:SIZE|SPACEAVAIL|SPACEFREE))\b",
    "ActiveKeyboards": r"\b(activeInputModes)\b",
}

def files(directories):
    for directory in directories:
        for source in sorted(directory.rglob("*.swift")):
            if not {"AppTests","ShellTests","Tests",".build",".swiftpm"}.intersection(source.parts):
                yield source

def audit(name, directories, manifest):
    declared = {row["NSPrivacyAccessedAPIType"] for row in plistlib.loads(manifest.read_bytes())["NSPrivacyAccessedAPITypes"]}
    used = set()
    for path in files(directories):
        code = re.sub(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"', " ", path.read_text(), flags=re.S)
        for family, pattern in FAMILIES.items():
            if re.search(pattern,code):
                used.add(PREFIX+family)
    print(f"{name}: used {sorted(used)}; declared {sorted(declared)}")
    return used == declared

if __name__ == "__main__":
    units = [IOS/"Packages"/p/"Sources"/p for p in ("BarkbellData","CardEngine","CoachDirector","DesignSystem","OpenGymCore")]
    ok = audit("App",[IOS/"App",IOS/"Shared",*units],IOS/"App/Resources/PrivacyInfo.xcprivacy")
    widget = audit("Widgets",[IOS/"Widgets",IOS/"Shared"],IOS/"Widgets/PrivacyInfo.xcprivacy")
    raise SystemExit(0 if ok and widget else 1)
