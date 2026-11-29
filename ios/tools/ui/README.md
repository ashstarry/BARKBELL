# Screen-fidelity tools (UI-001)

Four small tools for the loop in `handoff/UI-001-screen-fidelity.md`: render the mockup, screenshot the app,
compare, zoom. Nothing here downloads anything. Output goes to `ios/build/ui/<screen>/`.
Requirements already on this Mac: Google Chrome, Xcode simulators, `/opt/homebrew/bin/uv` with Pillow in its
offline cache (`uv run --offline --with pillow`).

## 1. `render-ref` — one phone of a prototype, at device size, @3x

```sh
ios/tools/ui/render-ref prototypes-and-scripts/v2/b1_training.html --phone 2 \
    --screen 09_logger --state rest --subs ios/tools/ui/subs/09_logger-rest.json --boxes
# -> ios/build/ui/09_logger/ref-rest.png (1206 x 2622) and boxes-rest.json / boxes-rest.txt
```

- `--phone N` picks the N-th `.iphone` on the page (1-based). The phone is resized to the device's logical size
  (`--device iphone-18-pro` default; `iphone-17e`, `iphone-18-pro-max`, `iphone-air` (420 × 912, safe top 68); or `--size WxH`), pinned at 0,0, rounded
  corners and the frame removed, everything else hidden, animations off.
- The mockup's 48 pt status row becomes the device's safe-area top (62 pt on 18 Pro) so content lines up with the
  simulator; `--keep-mockup-status` keeps 48. `--chrome blank` (default) hides the fake status text, island and home
  bar because the simulator draws its own.
- Fonts: `v2.css` is inlined with its Google `@import` removed and `@font-face` rules pointing at
  `ios/App/Resources/Fonts` (every Barlow Condensed weight incl. ExtraBold / ExtraBoldItalic, JetBrains Mono variable,
  Anton, Bangers, Permanent Marker, Special Elite). Deterministic, offline, same files as the app.
- `--subs file.json` changes content without touching the prototype (it is never edited):
  `{"replace": [["old html", "new html"]], "ops": [{"sel": "css selector", "text" | "html" | "attr" | "style" |
  "addClass" | "removeClass" | "before" | "after" | "remove": ..., "all": true}], "css": "extra rules"}`.
  Selectors are scoped to the chosen phone; a selector that matches nothing is an error.
  `{art:NAME}` expands to the image in `Artwork.xcassets/NAME.imageset`, so the reference can show the app's own art.
- `--boxes` writes every element's measured box (in points, relative to the screen) and its computed styles
  (`boxes-<state>.txt` is readable; only non-inherited / changed values are listed). Use it for the inventory.

## 2. `shoot` — the app on the simulator in a given state

```sh
ios/tools/ui/shoot 09_logger sim-rest -- -ui-fixture logger.rest
ios/tools/ui/shoot 09_logger es-rest -l es -- -ui-fixture logger.rest
ios/tools/ui/shoot 09_logger dt-xl -- -ui-fixture logger.rest -UIPreferredContentSizeCategoryName UICTContentSizeCategoryXL
```

Installs the last build from `ios/build/DerivedData`, sets the status bar to 9:58, launches with `-shell-testing`
plus your arguments, waits (`-w`, default 4 s; a cold launch needs ~7), screenshots to
`ios/build/ui/<screen>/<name>.png`. Default device "iPhone 18 Pro" (`-d` to change — the screens team uses the 18 Pro
only; the logger fixture can emulate other sizes, see below).

Screen fixtures are DEBUG launch arguments handled in `ShellRoot.swift`: `-ui-fixture logger.<state>` with
`rest ready over done pr editor coach`, plus `-ui-fixture-exercise <openGym id>` (e.g. `0840`, the longest name) and
`-ui-fixture-device 390x844x47` (lay the screen out at another phone's size and safe-area top, scaled to fit).
Add one enum per screen the same way (`App/Features/Workout/LoggerFixtures.swift` is the model).

## 3. `compare` — side by side, overlay, anaglyph, diff, three-up sheet, offsets

```sh
ios/tools/ui/compare ios/build/ui/09_logger/ref-rest.png ios/build/ui/09_logger/sim-rest.png --name rest \
    --before ios/build/screens/TASK-001/09_rest.png --boxes ios/build/ui/09_logger/boxes-rest.json
```

Writes `rest-side.png`, `rest-overlay.png` (50 %), `rest-anaglyph.png` (mockup red, app cyan: grey = aligned,
coloured fringes = drift — the fastest to read), `rest-diff.png`, `rest-sheet.png` (mockup | before | after, with
`--before`; `--ref-label` renames the first column) and `rest-offsets.txt` (with `--boxes`: for each mockup element
the shift in points that best aligns the app's pixels; `<-` marks anything beyond 2 pt, a high residual means the
content itself differs). Prints the share of differing pixels with the status bar masked (`--ignore-top`).

## 4. `zoom` — the same rectangle from both, stacked

```sh
ios/tools/ui/zoom ref.png sim.png /tmp/z.png 230 650 390 700 --magnify 2   # points
```

## Gotchas found on screen 09 (apply them everywhere)
- CSS borders add to a content-sized box (`padding + border + content`); SwiftUI `strokeBorder` draws inside. Use
  `bbBox(...)` and add the border width to the padding.
- `Font.custom(_:size:relativeTo:)` rounds to whole points (13.5 px renders as 14). Use `.bbFont(face, 13.5, ...)`
  for fractional CSS sizes; `BBFont.face(.barlow(800), 12)` for whole sizes. `BBFace` names the exact weight file.
- `line-height: 1` (or any value smaller than the font's content height): give the Text a frame of exactly that
  height; SwiftUI centres the overflowing glyphs the way CSS does.
- `.buttonStyle(.plain)` fades disabled buttons; logged rows must keep full colour: use `BBPressStyle()`.
- `text-transform` vs. literal capitals: only transform what the CSS transforms (the pinned note is mixed case).

## Several agents at once
Each agent uses its own simulator and its own derived-data folder so builds and installs never collide:
`export BB_SIM="iPhone 18 Pro Max" BB_DERIVED="$PWD/ios/build/dd-<group>"` — `shoot` reads both; pass the same
folder to `xcodebuild -derivedDataPath` and the matching `--device` to `render-ref`.
