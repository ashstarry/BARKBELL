# OpenGymCore port log

The reference is DuarteSantos8/openGym at `e4a68a94`. Node v21.6.0 runs the original modules from the local checkout. The iOS product contains Swift and local package resources. It uses the system JavaScriptCore framework for the larger rule engines.

## Module ledger

A case is one generated input/output record. A record can include a complete routine, a sequence of transitions, multiple numeric assertions, or both return values and mutations. The counts below refer to the reference files consumed by the passing Swift suites.

| Tranche 1 | Implementation and rationale | Golden cases |
|---|---|---:|
| plates | Swift. Native inventories, stamped edits, load classification, bounded quarter-unit search, multiset changes and drop grids serve the in-session logger and extensions. | 8,054 |
| bar | Swift. Unit-specific equipment markings and exercise overrides can be read in a widget. An explicit zero is a real counterbalanced bar. | 940 |
| bw-load | Swift. Movement classification, per-rep contribution, session check-ins, timed weigh-ins and nearest-reading lookup use immutable native values. | 945 |
| warmup-ramp | Swift. Generated, saved and legacy warm-ups, work-set changes, and per-side rows stay available to the live workout. | 3,873 |
| warmup-snap | Swift. Steps, owned weights, counted plates and custom grids can run in an extension. | 1,837 |
| strength-level | JavaScriptCore. Grading uses the original standards and age interpolation with the large history/one-rep-max path, including eight formulas, side sets and per-bell historical conversion. It shares the closed local rule bundle with progression. | 3,691 |
| progression | JavaScriptCore. The 1,043-line rule module, rule descriptions and reachable helpers preserve prescription priority, session history, assisted lifts, dumbbell meaning, unit pins, ladders, per-set edits and deloads. The generator uses the parser shipped inside Node 21. | 1,316 |
| typo-check | Swift. A small logger predicate compares the typed load and reps to an earlier row and personal bests. | 356 |
| incline | Swift. Pure grade and resistance normalization, equipment classification and column precedence. | 341 |
| speed | Swift. Typed display units, km/h storage, input-field conversion and locale-aware formatting. | 8,096 |

| Tranche 2 | Implementation and rationale | Golden cases |
|---|---|---:|
| workout-model | Swift for mode and phase resolution, completed work, volume, split sets, rep bursts and drop math. The session editor uses the original JS for complex nested row mutations that preserve legacy fields. | 401 |
| equipment | Swift. Native checklist availability, accessories, gym profiles and legacy bench/roller migrations. Comparisons include every historical catalogue exercise. | 6,227 |
| machine-kinds | Swift with generated upstream tables. The picker can search the 27 machine kinds, resolve equipment groups and remove a missing machine. | 526 |
| exercise-substitutes | Swift with the reviewed family table. Candidate priority and muscle/category fallbacks preserve incoming order. The entire historical catalogue is exercised as possible search subjects. | 6,707 |
| active-exercise-swap | Swift. Native value semantics preserve occurrence metadata and support confirmation before grouped or logged edits. | 144 |
| starter | Swift with generated starter templates, programmes and away-plan tables. Equipment fitting, scoring and string-ID tie breaks work with the native picker. Inject a routine ID factory for deterministic builds. | 967 |

| Tranche 3 | Implementation and rationale | Golden cases |
|---|---|---:|
| cardio-kind | Swift. Name and equipment classification, drill exceptions and starting speeds are small native lookups. | 171 |
| circuit | Swift for the clock, step layout, pause/resume, transitions and Lock Screen cues. JavaScriptCore runs the larger configuration, logging, scoring and programme rules. | 544 |
| cardio-goals | Swift. Local week boundaries, compatible exercise IDs and units support weekly aggregation on-device. | 279 |
| recovery | JavaScriptCore. The 581-line fatigue engine uses its original effort, decay, muscle and history helpers. A compact classification index resolves historical IDs and aliases. | 1,033 |
| forgotten-workout | Swift. Native, clock-injected idle and gym-exit decisions, saved end times, snooze handling and 24-hour reopen records. The app can persist the device-state snapshot. | 131 |
| vitals | Swift. Native interval merging, sleep-day attribution and sensor data normalization with explicit time-zone inputs. | 52 |
| activities | JavaScriptCore. The 357-line sports import and merge module handles XML, deduplication, histories and tombstones with two local helper slices. | 148 |
| heart-rate | Swift. Native sample cleaning and post-workout session/set/rest aggregation. | 58 |

| Tranche 4 | Implementation and rationale | Golden cases |
|---|---|---:|
| exercise-catalogue | Node projects the 215 ordered roster IDs and source text into one compact bilingual resource. Swift validates it and provides ID lookup. | 215 |

**Total: 47,052 golden cases** across 24 logic modules and the catalogue (as printed by `generate.mjs`). Each exercise has a localized name, body part, equipment, target, secondary muscles and instructions. There are 1,198 steps in each language.

## Deliberate deviation 1 — illustrated exercise roster

Every replacement search and explicit live swap limits replacement candidates to the 215 BARKBELL IDs (the founder's 200 plus the 15 lifts of TASK-015). `StarterPlanner`, `ExerciseSubstitutes` and `ActiveExerciseSwap` also accept an `allowedIDs` set to narrow that roster. Older workouts can supply an exercise outside it as a search subject. A search can return no replacement.

The starter generator records the unrestricted output first. It then temporarily narrows the enumerable exercise index in the generator process and calls the original JS again with the same template, equipment and machines. IDs minted for a new routine are normalized by identity in both results. Of 104 plan builds, 58 changed under the restriction. All 104 Swift builds matched the restricted reference. Tests separately exercise an empty allowlist, a single allowed candidate with a higher-scoring excluded alternative, curated and fallback candidates, weekly plans and live swaps.

## Deliberate deviations 2 and 3 — logged sides and minutes

2. An occurrence with either unilateral side completed carries recorded work, even while its parent row is unchecked. An unconfirmed swap requests confirmation. A confirmed swap inserts the new occurrence, preserving both limb records and their original completion flags. The generator uses the original logged-occurrence branch as an independent oracle, then restores the real parent flag. Both limbs and grouped keep/detach decisions are covered.
3. The default activity summary passes recorded minutes through the existing upstream interpolation hook. A run lasting 42 minutes across 8.1 km reads “Run · 42 min · 8.1 km”. The custom translation overload retains control of wording and distance. Generated cases retain the original upstream text alongside the approved expectation.

## Integration and units

- `Mass.kilograms` and `Mass.pounds` distinguish the unit attached to a logged value. Native calculations convert inputs into the profile or exercise unit at their boundary. Bar markings and plate stocks stay per unit. A 20 kg default bar and a 45 lb default bar represent their respective racks. Cardio speed is stored in km/h. Recovery compares loads using kilogram anchors.
- `WorkoutSetRecord`, `ActiveExerciseEntry`, `ActiveExerciseSession` and `ProgressionTarget` have typed constructors for the logger. Flat JSON access preserves the open-ended fields of imported workouts. Feed the session's `record` to `TrainingHistory`; use `ForgottenWorkout.reminder` for a date-based notification decision. `CircuitClock` can run without initializing any JavaScript context.
- Construct `TrainingRules` per caller and reuse it for prescriptions and strength grading. The default metadata comes from the shared illustrated catalogue. Pass `additionalExercises` for custom or imported IDs when an equipment or name default must be resolved. The assessment year is injectable.
- `StarterPlanner.week` maps the selected weekdays (Sunday = 0) onto the template's existing rotation in Monday-first order. Repeated template slots keep their original order. New identifiers come from the caller's factory or Foundation UUID. Use `language: .spanish` for Spanish routine titles.

```swift
import OpenGymCore

let planner = try StarterPlanner()
let week = planner.week(
    equipment: ["dumbbell", "bench", "adjustable bench"],
    days: [1, 3, 5],
    language: .spanish
)
let benchText = planner.catalogue["0025"]?.text(.spanish)

let plates = PlateCalculator(PlateInventory(.lb))
let row = plates.row(kind: .pairs, total: .pounds(135), base: .pounds(45))
// row?.stack.plates is [.pounds(45)] on each side.
```

## Verification scope

The Swift tests compare native operations and the bundled JavaScriptCore operations with Node outputs, including public wrapper conversions and mutable state changes. Upstream tests that enter through web, Watch, store, print, CSV or sync callers exercise the fitness-module boundary where applicable. Those products' persistence and UI lifecycles belong to their own targets. The upstream plate property tests are ported as deterministic Swift property tests with an independent exhaustive solver. Time-zone fixtures pin their test zone or dates; production APIs accept the device zone or explicit timestamps. Fractional cardio/recovery outputs allow relative/absolute numeric error up to `max(1, abs(expected)) * 1e-13` across math libraries; integers, keys and array order compare exactly.

[Regeneration command](tools/golden/README.md) · [Verified commands and test totals](Packages/OpenGymCore/STATUS.md)

## Attribution and Spanish text

openGym code and original data are copyright Duarte Santos and contributors, distributed under AGPL-3.0. Of the 215 roster entries, 118 carry the upstream ExerciseDB text-source marker and 97 carry the openGym marker. ExerciseDB v1 text originated with AscendAPI and reached openGym through Hasan Emir Yıldırım's dataset under MIT. The full MIT notice is included with the package. [openGym source](https://github.com/DuarteSantos8/openGym/tree/e4a68a94) · [ExerciseDB dataset](https://github.com/hasaneyldrm/exercises-dataset) · [Bundled notice](Packages/OpenGymCore/Sources/OpenGymCore/Resources/ExerciseTextNotice.txt) · [AGPL text](Packages/OpenGymCore/LICENSE)

The Spanish catalogue supplies all 215 names (one is corrected, see deviation 4) and the instructions for 116 exercises. BARKBELL supplies 522 translated steps for the remaining 99 exercises. Each supplement records the SHA-256 digest of its English source steps. Regeneration fails if the English source changes without a corresponding translation update. [Spanish supplement](tools/golden/roster-es-supplement.json)

## TASK-003 — Display-unit prescriptions
Canonical storage stays in kg. Compute nearest plate pair from 45 lb / 20 kg (steps 5 lb / 2.5 kg), including the empty bar minimum. For other equipment use LoadingProfile's grid, with 5 lb / 2.5 kg as fallback. Warmups and proposed increases use the same grid. An unweighted movement stays at zero. Use the existing per-bell bench reference for starter calibration of incline dumbbell press 0314, which has no specific upstream standard. Upstream strength ranking is unchanged.

## TASK-010 — Sets filled in from the plan
Not a change to any ported module: the app filters what it feeds them. A set filled in from the plan when the user ends a workout (`SetEntry.isFilledFromPlan`, rulebook §5.4) is left out of every history record built for openGym (`TrainingStore.engineSession(_:runtime:withoutFilled:)` with `withoutFilled: true` in `history(_:)` and `trend(exerciseID:)`). It is dropped rather than marked not done because openGym's `typo-check.js bestsFor` reads every row, done or not, and a filled set must never raise "previous best"; progression then sees the workout as if the filled sets never existed (an exercise whose sets were all filled is skipped, so the next target repeats).

## TASK-012 — Training rules, second batch
- **Not ported, by design** (BARKBELL rules differ): openGym `streak.js` counts a *week* streak with banked freezes; BARKBELL's streak is by calendar day with a missed-day shift and a Rest Shield (`CardEngine/DayLedger.swift`). openGym `bodyweight.js` / `weigh-ins.js` average by calendar week and keep a day's *first* reading by default; BARKBELL uses a rolling 7-day mean of daily values where the *last* entry of a day wins (`App/Services/Training/BodyWeight.swift`).
- **Followed**: the library search (`App/Services/Training/ExerciseLibrary.swift`) uses openGym `exercises.js` `normalizeStr` folding (lowercase, accents removed) and its multi-word rule (every query word must appear in the move's text). openGym's typo tolerance and aliases are not used. Gear coverage is the existing `Equipment.available(_:equipment:machines:)` port.

## TASK-015 — 15 common lifts added to the roster
Added after a history-import test showed these lifts missing (`handoff/IMPORT-001.REPORT.md`). All 15 are upstream catalogue entries with their openGym ids; names, muscles, equipment, category, planning-index data, Spanish names and (where upstream has them) Spanish steps come from openGym unchanged. They sit in `prototypes-and-scripts/art_v1/exercise_list.json` next to their closest sibling, so the library lists them beside their relatives and swap lists (which keep roster order) can reach them.

| id | upstream name | text source | Spanish steps |
|---|---|---|---|
| 1162 | barbell standing military press | openGym | BARKBELL supplement |
| 0194 | cable overhead triceps extension (rope attachment) | ExerciseDB | upstream |
| 0327 | dumbbell incline row | ExerciseDB | upstream (name corrected, deviation 4) |
| 0318 | dumbbell incline curl | ExerciseDB | upstream |
| 0401 | dumbbell seated palms up wrist curl | ExerciseDB | upstream |
| 0385 | dumbbell reverse wrist curl | ExerciseDB | upstream |
| 2290 | dumbbell bulgarian split squat | openGym | BARKBELL supplement |
| 0648 | power clean | ExerciseDB | upstream (step 1 corrected, deviation 4) |
| 1533 | barbell snatch | openGym | BARKBELL supplement |
| 5122 | barbell clean and jerk | openGym | BARKBELL supplement |
| 0175 | cable kneeling crunch | ExerciseDB | upstream (steps 1–2 corrected, deviation 4) |
| 0406 | dumbbell shrug | ExerciseDB | upstream |
| 0095 | barbell shrug | ExerciseDB | upstream |
| 5656 | cable standing face pull (with rope) | openGym | BARKBELL supplement |
| 0225 | cable standing cross-over high reverse fly | ExerciseDB | BARKBELL supplement |

Strength standards, starter tables and substitute families are upstream's and unchanged: 1162 is openGym's own `press` strength standard, so it now grades. No new lift is in a substitute family; swaps reach them through upstream's muscle/category fallback. Barbell shrug 0095 and reverse wrist curl 0385 were added so that dumbbell shrug and palms-up wrist curl have two swap neighbours each (the roster had one other traps move and one other forearm move).

Golden regeneration kept honest: the generator was first re-run on the unchanged 200-move roster and reproduced every committed fixture byte for byte; only then was the roster extended. Afterwards, record by record: the 200 old catalogue records are identical; every old equipment and machine-kinds record is unchanged (15 new records each); 1,290 substitute records changed and every change is a new id entering a list with the old relative order kept (none unexplained); 14 starter plans and 17 starter substitutions changed, each because a new lift is now a candidate (the unrestricted upstream answers are unchanged). The oracle is still openGym's own JavaScript.

### Deliberate deviation 4 — reviewed text corrections
`tools/golden/roster-text-corrections.json` holds three corrections, each pinned to the digest (or exact text) of the upstream text it replaces; regeneration fails if upstream changes it, and the catalogue fixture records the upstream text next to the correction (`upstreamSteps`, `upstreamEsName`, `upstreamEsSteps`).
- 0175 cable kneeling crunch, steps 1–2 (EN and ES): upstream kneels facing away with the rope behind the head; the exercise is done facing the stack with the rope ends beside the head (as the picture shows).
- 0648 power clean, step 1 (EN and ES): a safe set-up as the first of the three on-screen cues — bar over mid-foot, hip-width stance, flat back, chest up.
- 0327 Spanish name: upstream "remo inclinado con mancuernas" is identical to 0293 dumbbell bent over row; it becomes "remo con mancuernas en banco inclinado".

### Deliberate deviation 5 — Olympic lifts are never picked automatically
`StarterPlanner` leaves category `olympic` out of its replacement candidates (plan fitting, `substituteFor`, the machine-removal re-fit); the restricted starter oracle removes them from its universe too. Without this, a barbell gym missing a sled or a jump rope would be handed a power clean, and a taken deadlift would become a snatch. The lifts remain in the library and offer each other on a manual swap (upstream's category rule already keeps them off non-Olympic swap lists).

### Deliberate deviation 6 — body-weight load direction per set (b29, `docs/02` §5.57)
openGym logs a body-weight move's `w` as the external load and decides its direction per exercise slot
(`target.assisted`, else the catalogue's assisted leverage machines): every set of the slot adds, or every set takes off.
BARKBELL keeps `SetEntry.kg` as that external load's size (≥ 0, unchanged) and adds an optional per-set direction,
`SetEntry.assistLoad` (schema V7; nil = the exercise's default: equipment `assisted` or openGym's assisted leverage
machines take off, every other body-weight move adds). Why: the founder asked for a +/− key on the number sheet, so a
band-assisted pull-up (BW−20) and a weighted one (BW+10) can sit on the same exercise; the logger's row and column
structure stays as it is (`BW`, `BW+10`, `BW−20` in the same weight cell).
- The effective load for records, NEW PR!, the 1-rep-max chart and progress is openGym `bw-load.js`
  (`BodyweightLoad.contribution`, ported unchanged): body weight × the movement's share ± the external load, never
  below zero, with the set's own direction passed as `assisted`. The body weight is the weigh-in nearest the workout
  (`BodyweightLoad.Timeline`, ported unchanged). A move openGym gives no share (a body-weight squat, a glute bridge)
  counts its added load alone; without any weigh-in the added load stands and an assisted set counts nothing.
  (`App/Services/Training/BodyweightLift.swift`.)
- The engine records handed to openGym's JavaScript (progression, typo check, recovery) still carry `w` = the size,
  as before; they do not read the per-set direction.
- Strength levels (`strength-level.js`) are shown only when a weigh-in and the user's sex are both known (founder
  rule 2026-11-30); openGym falls back to the male table for display, BARKBELL hides the level instead. The
  computation itself is upstream's, unchanged.
- The muscle map uses `recovery.js` unchanged: fatigue > 0.5 = recovering, retained strength < 1 (trained 14+ days
  ago) = dusty, else ready; "never trained" is every muscle the same workouts dated now still leave at the floor.

## b34 — Supersets and drop sets (`docs/02` §5.57)
Ported (Swift, golden-tested against the original JavaScript under Node; `tools/golden/superset.mjs`, 6,452 cases, after
replaying the 56 upstream scenarios of `supersetFlow.test.js` and `superset-meta.test.js`): `supersetFlow.js`
(`supersetFlowStep`, `nextUnfinishedUnit`, `stepUnitIndex`, `insertionIndexAfterCurrentUnit`, `restAfterSet`,
`restSecFor`, `ownExerciseRest`), `superset-meta.js` (`supersetMeta`, `setSupersetMeta`, `syncSupersetMeta`),
`history.js` (`supersetUnits`, `pairAdjacent`, `unpairSuperset`, `cleanupSg`, the drop-set branch of
`applyIntensifierPlan` with `on: 'last'`) and `backoff.js` (`isBackoff`, `backoffAt`, `backoffWeights`) →
`OpenGymCore/Superset.swift` (`SupersetFlow`, `SupersetGroups`, `DropPlan`). Drop weights use the already ported
`workout-model.js` `nextDropWeight`; logged drops ride on the engine record as openGym's `type: 'dropset'` + `drops`, so
`completedVolumeOf` counts them while progression, records and the 1-rep max read the row's own `w` / `r` (as upstream).
`backoff.js` is ported for parity; BARKBELL plans no back-off sets yet. The watch carries its own copy of the superset
step (`WatchLink/Superset.swift`, no OpenGymCore on the wrist); an AppTests suite (`WatchSupersetAgreementTests`)
asserts it equals `SupersetFlow.step` on ~10k random cases and over generated workouts.

### Deliberate deviation 7 — warm-ups are done alone in a superset
openGym runs `supersetFlowStep` after any completed row, warm-up ramp rows included, so a superset with warm-ups would
alternate A warm-up → B → A warm-up. BARKBELL logs a member's warm-ups with their usual rest on that member and starts
the alternation with the working sets (`TrainingStore.afterSetOrDrops`). Done rows are logged or missed rows.

### Deliberate deviation 8 — a reset between a risky pair's members
openGym's superset has no rest between members. BARKBELL adds `supersetGapSeconds` (default 0; a pair the catalogue reads
as risky — two heavy barbell compounds, the same target muscle, or both listing the lower back — gets 0:30 when linked,
the user can set 0). The rest after the round is openGym's `restSecFor` (the group's `sgRest`, else the longest member
rest; BARKBELL members have no rest of their own, so the profile's rest).

### Deliberate deviation 9 — drops on the spot and planned drops only on the last set
openGym's planned drop set stamps every work row unless `on: 'last'`; BARKBELL's plan finisher is always `on: 'last'`
(1–4 drops, default 1 × 20 %). Drops added during the workout ("Add a drop?") are offered only after an exercise's last
working set, never on body-weight, timed or cardio moves. Planned drops are re-based on what was really lifted when the
last set is logged (openGym computes them from the prescribed weight at build time). Drop weights step on 2.5 kg / 5 lb
(the unit's grid) rather than the user's plates. Unlogged drops are removed when the workout ends.
