# SPDX-License-Identifier: AGPL-3.0-only
"""Rebuild the bilingual seed from the founder's Markdown and reviewed bridges."""
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import re

PACKAGE = Path(__file__).resolve().parents[1]
DOCS = PACKAGE.parents[2] / 'docs'
RESOURCES = PACKAGE / 'Sources/CoachDirector/Resources'
COACHES = 'mack roxie rocco vera'.split()
TIERS = 'chill drill savage'.split()
CATALOG = [row.split('|') for row in (PACKAGE / 'Tools/catalog.tsv').read_text().splitlines()]
B_SCENARIOS = ('hired departing tierDown tierUp portrait dawn lunch rush night weekday lowSleep rested '
               'outdoor warmup over30 over120 over240 onTime reduced shortSet swapped typoHigh abandon '
               'record shortFinish pack returning dayOff failure saved').split()
EXERCISES = ('back_squat bulgarian_split_squat hip_thrust deadlift leg_extension leg_curl bench_press incline_press '
             'chest_press shoulder_press lateral_raise chest_fly lat_pulldown pull_up cable_row biceps_curl '
             'cable_accessory core incline_walk stairs rower bike treadmill_sprint tabata').split()
GROUPS = 'squat hinge push pull isolation cardio interval'.split()
# Anchor the editorial sampling below to the reviewed source edition. If a
# document changes, import its new text but hold it until a fresh review.
SOURCE_DIGESTS = {'B': '6b7ae68480f16d03371dab91873f247a353277ddb863027870a783d173918ab4', 'C': '10ce547d3304313962a44ec0ca6a6a481a517e11664e65a5aa083517a9982c18', 'E': '1c4dd8bf9d231daf18cafaeeaa145d06e8daae1a408a04bf8d9b0c3ba1eecec2'}
lines = []
counts = Counter()


def routing(key, tier):
    if key.startswith('widget'):
        return 'widget'
    if key.startswith('notify') or key in ('backgroundOver', 'forgotten'):
        return 'notification'
    if key.startswith('live'):
        return 'liveActivity'
    if key.startswith('over'):
        return 'banner' if tier == 'chill' else 'interrupt'
    if key in 'record lowSleep failure unwell shield saved cry abandon'.split():
        return 'interrupt'
    if key in ('ambient', 'exercise'):
        return 'banterBox'
    return 'banner'


def append(origin, key, coach, tier, en, es, *, exercise=None, group=None, reviewed=False):
    parts = [origin, key, coach, tier] + [x for x in (exercise, group) if x]
    base = '.'.join(parts).lower()
    counts[base] += 1
    ident = f'{base}.{counts[base]:02}'
    register = 'fact'
    if key in 'dayOff outdoor lowSleep failure unwell shield saved widgetShield widgetRest widgetUnwell'.split():
        register = 'care'
    elif key in ('cry', 'exercise', 'warmup'):
        register = 'warning'
    elif key == 'ambient':
        register = 'observer'
    elif '{' in en:
        register = 'data'
    row = dict(id=ident, coach=coach, tier=tier, scenario=key, register=register,
               forms=[routing(key, tier)], text=dict(en=dict(neutral=en), es=dict(neutral=es)),
               weight=1, cooldown='ambient' if key == 'ambient' else 'standard',
               tags=['reviewed' if reviewed else 'needsReview'])
    if exercise:
        row['exercise'] = exercise
    if group:
        row['group'] = group
    claim = {'record':'claimPR', 'lowSleep':'claimLowSleep', 'failure':'claimFailure', 'onTime':'claimOnTime',
             'reduced':'claimReduced', 'streak':'claimStreak', 'gold':'claimGold'}
    if key in ('over30','over120','over240','liveOver','backgroundOver'):
        row['tags'].append('claimOvertime')
    elif key in claim:
        row['tags'].append(claim[key])
    if 'phone-scrollers just like you' in en or 'thumb-scrolling velocity' in en:
        row['tags'].append('phoneUse')
    if en.startswith(('Your ankle stability looked','Seat’s way too low','Loaded the bar like a parade float',
                     'Your hands are shaking', 'Saw you rubbing your wrist')):
        row['tags'].append('observedForm')
    if reviewed and origin != 'bridge' and tier != 'savage' and counts[base] % 2 == 1:
        row['tags'].append('shareDown')
    lines.append(row)


def read(volume):
    return next(DOCS.glob('04'+volume+'_*')).read_text().splitlines()


def clean(text):
    return text.strip().removeprefix('"').removesuffix('"').replace('**', '')


def parse(volume):
    coach = tier = exercise = module = key = section = lang = None
    pending = {}
    source = next(DOCS.glob('04'+volume+'_*')).read_bytes()
    same_edition = sha256(source).hexdigest() == SOURCE_DIGESTS[volume]
    for line in source.decode().splitlines():
        if m := re.match(r'^## 场景 (\d+)', line):
            section = int(m[1])
            key = B_SCENARIOS[section-1]
        if m := re.match(r'^### (\d+)\.', line):
            exercise = EXERCISES[int(m[1])-1]
            coach = tier = None
            key = 'exercise'
        if m := re.match(r'^## 模块 ([A-D])', line):
            module = m[1]
            key = dict(A='cry', B='ambient', C='ambient', D='half')[module]
        if re.match(r'^(#+|[-*]) ', line):
            if m := re.search(r'[\x60](Mack|Roxie|Rocco|Vera)[\x60]', line):
                coach = m[1].lower()
        if section in (2, 22, 28) and (m := re.match(r'^#+ (?:分支 )?([AB])[.：]', line)):
            key = {2:['departing','arriving'],22:['typoHigh','typoLow'],28:['dayOff','shield']}[section][m[1]=='B']
        if m := re.match(r'^\s*(?:#### |[-*] )[*\x60]*([123])档', line):
            tier = TIERS[int(m[1])-1]
        if module == 'D' and re.match(r'^\d+\.', line):
            key = 'half' if '半程' in line else 'lastTwo'
        match = re.match(r'^\s*-\s+[*\x60]*(EN|ES)[*\x60]*[:：]\s*(.*)$', line)
        branch = re.match(r'^\s*-\s+\*(Gold Pull|Duplicate)\*:\s*(.*)$', line)
        if match:
            lang = match[1]
            value = match[2]
            variant = key
        elif branch and lang:
            variant = 'gold' if branch[1]=='Gold Pull' else 'duplicate'
            value = branch[2]
        else:
            continue
        if not value:
            continue
        if lang == 'EN':
            assert variant not in pending, line
            pending[variant] = clean(value)
            continue
        en, es = pending.pop(variant), clean(value)
        # Form-cue copy and the all-intensity shield/rest passages are shared.
        for c in [coach] if coach else COACHES:
            for t in TIERS if section == 28 or tier is None else [tier]:
                origin = volume.lower() + (module.lower() if module else '')
                # Explicitly reviewed source passages. Preserve all other drafts for editorial QA.
                ok = coach is None and volume == 'C' and not en.startswith('①')
                ok |= (volume == 'C' and en.startswith(('Glue your back to the pad', 'Keep your forearms stacked',
                          'Ease off the death grip', 'Tuck your elbows slightly', 'Maintain neutral spine',
                          'Keep the bar path strictly', 'Set the ankle roller', 'Maintain strict four-point',
                          'Keep forearms perpendicular', 'Maintain a two-second eccentric', 'Maintain a crisp 1-to-2')))
                ok |= en.startswith(('Takes me right back to ripping wax', 'Been a few days off the radar',
                          'Warmups logged', 'Card registered to your collection', 'Today is programmed supercompensation'))
                if module:
                    index = counts[f'{origin}.{variant}.{c}.{t}'.lower()] + 1
                    ok = index in REVIEWED_AMBIENT.get((module, c, t, variant), set())
                append(origin, variant, c, t, en, es, exercise=exercise, reviewed=ok and same_edition)
    assert not pending
    if volume == "B":
        assert len(lines) == 399, "Review lifecycle branch and all-tier alignment"


# Source order within each coach/tier. B & C are between-set decks. D
# uses separate halfway and final-two pools. Hold unobserved actions for editing.
REVIEWED_AMBIENT = {}
def select(module, variant, coach, tiers):
    for tier, digits in zip(TIERS, tiers.split('/')):
        REVIEWED_AMBIENT[module, coach, tier, variant] = {int(x) for x in digits}
for module, variant, cells in [
    ('A','cry',['234/234/4','124/1234/4','1234/1234/23','23/1234/']),
    ('B','ambient',['2456/3/23','23456/4/34','12356/356/','146/35/4']),
    ('C','ambient',['12456/345/','123/24/24','1346/256/','12356/26/']),
    ('D','half',['/12/2','1/12/','2/2/2','/1/']),
    ('D','lastTwo',['2//1','1//1','1/12/2','1/12/1']),
]:
    for coach, tiers in zip(COACHES, cells):
        select(module, variant, coach, tiers)
for volume in 'BCE':
    parse(volume)
assert sum(row['id'].startswith('e') for row in lines) == 240
assert sum(row['id'].startswith('c.') and row['id'].endswith('.01') for row in lines) == 288
# 04A's system modals exist only in Chinese. Treat changes to their source as a review signal.
system = '\n'.join(read('A'))
for anchor in ('再歇 60 秒','卡包尚未锁定','身体不舒服，提前收工','45 分钟'):
    assert anchor in system, anchor
def translations(name):
    return {key: (en, es) for key, en, es in (line.split('|') for line in (PACKAGE/'Tools'/name).read_text().splitlines())}

alternates = translations('alternates.tsv')
group_cues = translations('group_cues.tsv')
exercise_cues = translations('exercise_cues.tsv')
assert set(exercise_cues) == set(EXERCISES)
assert set(alternates) == {r[0] for r in CATALOG}
for key, _, en, es in CATALOG:
    for coach in COACHES:
        for tier in TIERS:
            if key == 'over240' and tier == 'drill':
                en_line, es_line = 'Clock still running. +{overtime}s.', 'Sigue corriendo. +{overtime}s.'
            else:
                en_line, es_line = en, es
            if key == 'exercise':
                for movement, cue in exercise_cues.items():
                    append('bridge', key, coach, tier, *cue, exercise=movement, reviewed=True)
                for group in GROUPS:
                    append('bridge', key, coach, tier, *group_cues[group], group=group, reviewed=True)
                    append('bridge', key, coach, tier, *alternates[key], group=group, reviewed=True)
            else:
                append('bridge', key, coach, tier, en_line, es_line, reviewed=True)
                append('bridge', key, coach, tier, *alternates[key], reviewed=True)
for line in lines:
    for variants in line['text'].values():
        for key, value in variants.items():
            variants[key] = re.sub(r'(\{(?:overtime|seconds)\})s\b', r'\1', value)
(RESOURCES/'seed_lines.json').write_text(json.dumps(dict(version=1, lines=lines), ensure_ascii=False, indent=2)+'\n')
print(Counter(row['id'].split('.')[0] for row in lines))
