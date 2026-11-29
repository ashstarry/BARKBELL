# Watch screens — how they are built

The native screens of the watch app. Spec: `docs/08_UI_SPEC_V2.md` §12. Mock-up (the source of truth for looks):
`prototypes-and-scripts/v2/watch/watch.html` + `watch.css`, rendered in `ui-screens-v2/watch/watch_v2*.png`.
Each mock-up cell has a number (W01–W36); the same number names its fixture here.

## Rules
- **No coach sentences on the wrist.** Only the coach's cut-out, fixed sound words, numbers and short labels.
  Fixed words come from `WristWord` (WatchLink) or `Lex` (`Kit/Words.swift`), English and Spanish.
- **One big key per screen.** Every touch target is at least 54 design points high.
- **The coach follows the phone.** Screens take `Coach` and `Pose` from the models; never hard-code Mack.
- The system draws the time in the top-right corner; never draw a clock of your own.
- Swift 6 language mode, zero warnings. No third-party code.

## The canvas
Screens are drawn on a fixed 198 × 242 design canvas (the 45 mm watch; 1 CSS px of the mock-up = 1 design
point) that `Face` scales to the watch in hand. Positions and sizes are written in design points:

    Face(Ink.night) {                       // or Face(backdrop: { … }, content: { … })
      Sticker("REST").at(14, 9)             // CSS left / top
      CoachCut(coach: coach, pose: .waiting, width: 184).at(right: -74, top: 80)
      T("0:42", .anton, 78).colour(Ink.lime).outline(Ink.black, 8).at(11, 32)
      Pressable(action: wrist.primary, primary: true) { Slab("GO NOW", tone: .ghost, pressed: $0) }
        .box(182, 54).at(left: 8, bottom: 8)
    }

- `Kit/Canvas.swift` — `Face`, `.at(…)`, `.box(…)`, `Ink` colours, `\.unit` (multiply by it in custom drawing).
- `Kit/Lettering.swift` — `T`: all display text. Its frame is the CSS line box, so mock-up `top` / `left` values
  carry over; `.outline` = `-webkit-text-stroke` + `paint-order: stroke fill`; `.hardShadow`; `.limited(to:)`.
- `Kit/Pieces.swift` — `Sticker`, `Chip`, `AlarmChip`, `Slab`, `Key`, `Pressable`, `TitleLine`, `Notch`,
  `CoachCut`, `CardBack`, `PackArt`, `StatRow`, `CrownRail`, `GlyphView`.
- `Kit/Backdrops.swift` — `Rays` (takes the mock-up's conic-gradient numbers), `Halftone`, `Burst`, `SoundWord`.
- `Kit/Words.swift` — `Lex`, `Fmt` (number formats), `WristActions` (`@Environment(\.wrist)`).
- `Pages/SetPage.swift`, `Pages/RestPage.swift` — the reference pages.

Art: `Art.xcassets`, built by `ios/tools/watch/build_art.py` from the accepted production art
(`coach_<id>_<pose>`, `coach_<id>_face`, `pack_standard`, `pack_gold`, `card_back`). PNGs are not in git.

## Fixtures and screenshots
Debug builds show one screen with fixed data when launched with `--screen W05 [--coach roxie] [--lang es]`
(`Fixtures/`). `ios/tools/watch/shot.sh [-b] [-c coach] [-l es] <out-dir> W05 W07 …` builds (`-b`), installs,
launches and screenshots on the "UI Watch 45" simulator (396 × 484 px = the canvas at 2×). Compare each shot
with the mock-up cell of the same number.
