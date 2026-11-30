# BARKBELL

A free strength and cardio tracker for iPhone and Apple Watch with four comic-book coaches who talk back.
No account, no ads, no purchases, no server: your training stays on your device and in your own iCloud.

Website: https://ashstarry.github.io/BARKBELL/ · [Privacy](https://ashstarry.github.io/BARKBELL/privacy.html) · [Terms](https://ashstarry.github.io/BARKBELL/terms.html) · [Support](https://ashstarry.github.io/BARKBELL/support.html)

## What is in this repository
The app's source code (`ios/`): SwiftUI, SwiftData, HealthKit, WidgetKit, ActivityKit and a watchOS app, iOS 17 or
later. The fitness core is built on [openGym](https://github.com/DuarteSantos8/openGym) by Duarte Santos (AGPL-3.0);
`ios/OPENGYM_PORT.md` records how it was brought over and every deliberate difference.

## What is not in it
BARKBELL's artwork, the coaches' lines and voices, the cards' text, the sound effects and the music are original
works and are **not** open source: they are not in this repository and may not be reused. Without them the project
builds, but the coaches have nothing to say and the screens have no pictures. Signing settings and keys are local
files that are never committed.

## Licence
The code is licensed under the GNU Affero General Public License, version 3 only (`LICENSE`). Third-party notices:
`ios/App/Resources/Notices/NOTICES.md`. The fonts in `ios/App/Resources/Fonts` keep their own licences (see the
`Licenses` folder there). The name BARKBELL, the characters Mack, Roxie, Rocco and Vera, and all art, copy, voice,
sound and music are © their owner, all rights reserved.

## Building
Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen): copy `ios/Local.xcconfig.example` to
`ios/Local.xcconfig`, set your development team, run `xcodegen generate` in `ios/`, open the project.

Entertainment and information only, not medical advice. The coaches are fictional satire.

Public copy of commit `e043915b`.
