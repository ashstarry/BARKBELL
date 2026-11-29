# SPDX-License-Identifier: AGPL-3.0-only
"""Run with Python 3 from any directory. Copy is proprietary; see the project brief."""
import csv
import hashlib
import json
from pathlib import Path
import re

PACKAGE = Path(__file__).resolve().parents[1]
BIBLE = PACKAGE.parents[2] / "docs/04D_FULL_60_TCG_CARDS_BIBLE_ZH.md"
OUTPUT = PACKAGE / "Sources/CardEngine/Resources/cards.json"
TRAITS = dict(zip("守时 下肢 燃脂 破界 死忠 上肢".split(),
                  "blitz leg cardio pr streak upper".split()))

# Build the same closed, composable predicate language decoded by Swift.
def condition(metric, minimum=1, maximum=None, strict=False, required=(), alternatives=()):
    result = dict(metric=metric, minimum=minimum)
    if maximum is not None:
        result["maximum"] = maximum
    if strict:
        result["strictMinimum"] = True
    if required:
        result["all"] = required
    if alternatives:
        result["any"] = alternatives
    return result


def fact(name, minimum=1, maximum=None, **kwargs):
    return condition({"fact": {"kind": name}}, minimum, maximum, **kwargs)


def sets(minimum=1, metric="sets", required=(), **filters):
    return condition({metric: {"matching": filters}}, minimum, required=required)


def minutes(*filters, minimum=0, continuous=False):
    key = "continuousCardioMinutes" if continuous else "cardioMinutes"
    return condition({key: {"anyOf": filters}}, minimum, strict=minimum == 0)


def movement(*tags, minimum=1):
    return sets(minimum, movements=tags)


full = fact("full")
lower = sets(region="lower")
records = sets(personalRecord=True)

# Each numbered row transcribes one 04D condition. Star values are extracted
# directly from that row's bold triples in the bible.
RULES = [
    (fact("zeroOvertime"), "times"),
    (movement("squat"), "flat times"),
    (minutes({"minimumIncline": 10}, {"kinds": ["stairs"]}, minimum=15), "times"),
    (records, "times"),
    (fact("streakDays", 7), "add"),
    (fact("punctual"), "flat"),
    (fact("volumeSteps"), "add"),
    (full, "times extraPack"),
    (movement("hipThrust", "deadlift"), "add"),
    (movement("benchOrChestPress"), "flat"),
    (movement("backRowPulldownPullup", minimum=8), "add"),
    (minutes({"kinds": ["stairs"]}, minimum=12), "flat add"),
    (fact("startMinute", 300, 539, required=[full]), "add"),
    (fact("startMinute", 1260, required=[full]), "add"),
    # // DECISION: Evening starts at 18:00 local finish time on Friday or Saturday.
    (fact("endMinute", 1080, required=[full, fact("endWeekday", 6, 7)]), "add"),
    (sets(equipment=["cable", "fixedMachine"]), "flat"),
    (minutes({"intervals": True}), "add"),
    (sets(planned=True, heavy=True, minimumReps=1, maximumReps=5), "add"),
    (minutes({"kinds": ["treadmill"], "minimumIncline": 12}, minimum=20, continuous=True), "flat"),
    (sets(metric="distinctExercises", progressionReady=True), "add"),
    (fact("firstWorkoutAfterShieldDays", 3, required=[fact("daysSinceShieldBonus", 14)]), "add"),
    (sets(region="upper", required=[lower]), "add"),
    (movement("splitSquatOrLunge"), "add"),
    (fact("endWeekday", 2, 2, required=[full, lower]), "add"),
    (movement("shoulderPressOrLateralRaise"), "flat"),
    (sets(4, superset=True), "add"),
    (fact("usedSubstitute", required=[full]), "add"),
    (minutes({"minimumBPM": 130, "maximumBPM": 155}, minimum=15), "add"),
    (minutes({"kinds": ["rower", "airBike"]}), "flat"),
    (movement("deadlift"), "flat"),
    (fact("warmThenTarget"), "add"),
    (fact("sleepHours", 7.5), "add"),
    (fact("outdoorSyncThisWeek", required=[fact("strengthCompletedThisWeek")]), "add"),
    (fact("durationPercent", 0, 110, required=[full]), "add"),
    (sets(6, equipment=["fixedMachine"]), "flat"),
    (sets(planned=True, dropSet=True), "add"),
    (movement("curlOrPushdown"), "flat"),
    (sets(3, metric="trailingWorkSets", region="core", planned=True, required=[full]), "add"),
    (fact("perfectWeekEnd", required=[full]), "add"),
    (fact("always", alternatives=[fact("sharedPlan"), fact("traded"), fact("posted")]), "add"),
    (fact("always"), "flat"),
    (sets(equipment=["dumbbell"]), "flat"),
    (fact("firstThreeClean"), "flat"),
    (sets(region="lower", equipment=["fixedMachine"]), "flat"),
    (minutes(minimum=10), "flat"),
    (sets(equipment=["barbell"]), "flat"),
    (sets(minimumIncrease=True), "add"),
    (sets(equipment=["bodyweight"], movements=["pullupDipPushup"]), "flat"),
    (movement("pulling", "deadlift", "backRowPulldownPullup"), "flat"),
    (fact("punctual", 5), "add"),
    (sets(12, includeWarmups=True, required=[lower]), "flat"),
    (movement("facePullOrReverseFly"), "add"),
    (fact("always", alternatives=[minutes({"kinds": ["rope"]}), minutes({"fast": True}, minimum=8)]), "flat"),
    (fact("note"), "add"),
    (fact("streakDays", 3), "add"),
    (fact("endMinute", 690, 840, required=[full]), "add"),
    (fact("always", alternatives=[movement("calfRaise"), minutes({"uphill": True}, {"kinds": ["stairs"]})]), "flat"),
    (fact("headphones", required=[full]), "add"),
    (fact("full", required=[fact("allPlannedSets")]), "add"),
    (full, "baseFraction"),
]

SCALING = {2: (1, None), 5: (7, 4), 6: (1, None), 7: (1, 4), 10: (1, None),
           16: (1, None), 20: (1, 3), 25: (1, None), 30: (1, None),
           37: (1, None), 42: (1, None), 44: (1, None), 46: (1, None),
           48: (1, None), 49: (1, None)}


def effect(trigger, kind, amount, scaling=None):
    obj = dict(kind=kind, amount=amount, condition=trigger)
    if scaling:
        obj["perUnits"], cap = scaling
        if cap:
            obj["maxStacks"] = cap
    return obj


def main():
    # // DECISION: 04D supplies EN names and ZH flavour. Supply original EN/ES flavour and ES names.
    production = json.loads((PACKAGE.parents[2] / "assets/production/copy/cards.json").read_text())
    copy = production["cards"]
    labels = {group: {key: {lang: value[lang] for lang in ("en", "es")} for key, value in production[group].items()}
              for group in ("traits", "ranks")}
    OUTPUT.with_name("labels.json").write_text(json.dumps(labels, ensure_ascii=False, indent=2) + "\n")
    source = [line for line in BIBLE.read_text().splitlines() if line.startswith("| **#")]
    assert len(source) == len(RULES) == len(copy) == 60
    # Star triples are tunable upstream. Guard the hand-transcribed conditions
    # and localized flavour against silent semantic drift.
    clauses = [line.strip("| ").split(" | ")[3:] for line in source]
    pattern = r"\*\*[^*]*?/[^*]*?/[^*]*?\*\*"
    semantics = "\n".join(re.sub(pattern, "<stars>", effect_text) + flavour for effect_text, flavour in clauses)
    assert hashlib.sha256(semantics.encode()).hexdigest() == '8546c48ce079c1bb215bbaa5ca1af979ea912db52eb5869578d6ac120880c385', "Update changed conditions or flavour"
    cards = []
    for n, (line, rule) in enumerate(zip(source, RULES), 1):
        title, trait, _, description, _ = line.strip("| ").split(" | ")
        ident = re.search(r"#(\d{3})", title)[1]
        assert int(ident) == n
        name = title.split(chr(96))[1]
        spanish = copy[ident]["name"]["es"]
        en, es = (copy[ident]["flavour"][language] for language in ("en","es"))
        trigger, operations = rule
        kinds = operations.split()
        triples = [re.findall(r"\d+(?:\.\d+)?", span) for span in re.findall(r"\*\*(.*?)\*\*", description)]
        triples = [values for values in triples if len(values) == 3]
        assert len(triples) == len(kinds), ident
        levels = {}
        for star in range(3):
            effects = []
            for kind, values in zip(kinds, triples):
                value = float(values[star])
                if kind in ("extraPack", "baseFraction"):
                    value /= 100
                scaling = SCALING.get(n) if kind != "times" else None
                effects.append(effect(trigger, kind, value, scaling))
            if n == 1 and star == 2:
                effects.append(effect(trigger, "extraPack", 1))
            if n == 4:
                effects.append(effect(sets(2, personalRecord=True), "times", 1.3))
            levels[str(star + 1)] = effects
        rarity = "legendary" if n <= 8 else "epic" if n <= 22 else "rare" if n <= 40 else "common"
        cards.append(dict(id=ident, slug=re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-"),
                          name=dict(en=name, es=spanish), rarity=rarity,
                          trait=TRAITS[trait.split()[-1]], flavour=dict(en=en, es=es), levels=levels))
    OUTPUT.write_text(json.dumps(cards, ensure_ascii=False, indent=2) + "\n")


if __name__ == "__main__":
    main()
