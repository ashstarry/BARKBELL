<p align="center">
  <img src="docs/img/hero-wide.webp" width="760" alt="Mack, Roxie, Vera and Rocco, BARKBELL's four comic-book coaches">
</p>

<h1 align="center">BARKBELL</h1>

<p align="center">
  A free strength and cardio tracker for iPhone and Apple Watch with four comic-book coaches who talk back.<br>
  No account, no ads, no purchases, no server: your training stays on your device and in your own iCloud.
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6840544844">Download free on the App Store</a> ·
  <a href="https://barkbell.fun/">Website</a> · <a href="https://barkbell.fun/privacy.html">Privacy</a> ·
  <a href="https://barkbell.fun/terms.html">Terms</a> · <a href="https://barkbell.fun/support.html">Support</a>
</p>

<p align="center">
  <img src="docs/img/scr-en-logger-late.webp" height="440" alt="The set logger: barbell squat, last session's numbers, plates per side and the rest clock">
  &nbsp;
  <img src="docs/img/scr-en-lock.webp" height="440" alt="Logging a set from the Lock Screen without unlocking the phone">
  &nbsp;
  <img src="docs/img/scr-en-watch.webp" height="210" alt="Logging a set on Apple Watch">
</p>
<p align="center"><sub>Log a set in the app, straight from the Lock Screen, or on your wrist.</sub></p>

<p align="center">
  <img src="docs/img/card-002.webp" height="200" alt="A collectible card">
  <img src="docs/img/card-016.webp" height="200" alt="A collectible card">
  <img src="docs/img/card-004.webp" height="200" alt="A collectible card">
</p>
<p align="center"><sub>Every workout opens a pack. Put three cards in your deck and they score your sets.</sub></p>

## Built on openGym
BARKBELL's training brain comes from [openGym](https://github.com/DuarteSantos8/openGym), the open-source gym
tracker by Duarte Santos (AGPL-3.0). Thank you. From openGym BARKBELL takes the exercise catalogue and its text, the
starter plans, the machine and substitute tables and the strength standards, and the rules behind progression,
warm-up ramps, plate math, strength levels, recovery, cardio, circuits, typo checks and forgotten-workout detection.

Smaller modules are ported to Swift; the larger rule engines run as openGym's original JavaScript inside the app.
Every port is checked against golden outputs produced by running openGym's own code (tens of thousands of cases).
[`ios/OPENGYM_PORT.md`](ios/OPENGYM_PORT.md) lists each module, how it was brought over and every deliberate
difference. That is also why BARKBELL's code is AGPL-3.0, and the app's About page credits openGym with a link.

## What is in this repository
The app's source code (`ios/`): SwiftUI, SwiftData, HealthKit, WidgetKit, ActivityKit and a watchOS app, iOS 17 or
later.

## Artwork: free to use with credit
All of BARKBELL's pictures are in this repository (the asset catalogs under `ios/`) and may be used by anyone, for
anything, under **CC BY 4.0**: just credit "Art from BARKBELL (https://github.com/ashstarry/BARKBELL), CC BY 4.0". Details: `ASSETS-LICENSE.md`.

## What is not in it
The coaches' lines and voices, the cards' text, the sound effects and the music are not in this repository and are
not licensed. Without them the project builds, but the coaches have nothing to say. Signing settings and keys are
local files that are never committed.

## Licence
The code is licensed under the GNU Affero General Public License, version 3 only (`LICENSE`). Third-party notices:
`ios/App/Resources/Notices/NOTICES.md`. The fonts in `ios/App/Resources/Fonts` keep their own licences (see the
`Licenses` folder there). The pictures are CC BY 4.0 (`ASSETS-LICENSE.md`). The coaches' lines and voices, the
cards' text, the sound effects and the music are © their owner, all rights reserved, and the name BARKBELL is not
licensed as a brand.

## Building
Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen): copy `ios/Local.xcconfig.example` to
`ios/Local.xcconfig`, set your development team, run `xcodegen generate` in `ios/`, open the project.

Entertainment and information only, not medical advice. The coaches are fictional satire.

Public copy of commit `b640e824`.

[Open Source Alternative](https://opensourcealternative.dev/)
