// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI
import XCTest
@testable import BARKBELL

/// TASK-031, every key answers with exactly one sound: the shared key styles' default levels, the override, `.none`,
/// the level → moment → sound and haptic mapping, the small key's gap, and a scan that keeps hand-made click cues
/// from creeping back next to the styles' own.
@MainActor final class KeySoundsTests: XCTestCase {
    private var playback: FakePlayback!
    private var clock: ManualClock!
    private var haptics: [MomentHaptic] = []
    private var on = true

    override func setUp() async throws {
        playback = FakePlayback()
        clock = ManualClock()
        haptics = []
        on = true
    }

    private func engine() -> SoundEffects {
        let clock = clock!, url = URL(fileURLWithPath: "/dev/null")
        return SoundEffects(silent: false, playback: playback, gate: FakeGate(),
                            enabled: { [unowned self] in on }, foreground: { true }, uptime: { clock.now },
                            files: { _ in url }, haptics: { [unowned self] in haptics.append($0) },
                            sleep: { clock.now += $0; await Task.yield() })
    }

    // MARK: the styles decide

    func testEachSharedStyleHasItsDefaultLevel() {
        // The filled big key is level 1, in every size and colour.
        XCTAssertEqual(BBActionButtonStyle().keySound, .big)
        XCTAssertEqual(BBActionButtonStyle(height: 56, fontSize: 22, arrow: nil, fill: BBColor.red).keySound, .big)
        XCTAssertEqual(BBOnboard.ActionStyle().keySound, .big)
        XCTAssertEqual(BBButtonStyle(.primary).keySound, .big)
        // A ghost lit lime as the obvious next step is filled too; the plain ghost is a small key.
        XCTAssertEqual(BBButtonStyle(ghost: .init(lit: true)).keySound, .big)
        XCTAssertEqual(BBButtonStyle(ghost: .init()).keySound, .small)
        XCTAssertEqual(BBButtonStyle(.outlined).keySound, .small)
        // Every other style: the small key.
        XCTAssertEqual(BBPressStyle().keySound, .small)
        XCTAssertEqual(BBDemoButtonStyle().keySound, .small)
    }

    func testTheNearestOverrideWins() {
        for fallback in BBKeySound.allCases {
            XCTAssertEqual(bbResolvedKeySound(override: nil, fallback: fallback), fallback)
            for override in BBKeySound.allCases {
                XCTAssertEqual(bbResolvedKeySound(override: override, fallback: fallback), override)
            }
        }
        // `.bbKeySound` writes the override the styles read.
        var values = EnvironmentValues()
        XCTAssertNil(values.bbKeySoundOverride)
        values.bbKeySoundOverride = .choice
        XCTAssertEqual(values.bbKeySoundOverride, .choice)
    }

    func testANoneKeyReportsNothingAndTheDefaultReportsNowhere() {
        final class Box: @unchecked Sendable { var levels: [BBKeySound] = [] }
        let box = Box()
        let press = BBKeyPress { box.levels.append($0) }
        press(.none)
        XCTAssertEqual(box.levels, [])
        for level in BBKeySound.allCases where level != .none { press(level) }
        XCTAssertEqual(box.levels, [.big, .choice, .back, .small, .smallFelt])
        // Without the app root (previews, the package), a press goes nowhere.
        BBKeyPress.silent(.big)
    }

    // MARK: the engine answers

    func testTheHandlerMapsLevelsToTheFourClicks() async {
        let moments: [BBKeySound: SoundMoment?] = [
            .big: .stepForward, .choice: .choiceTapped, .back: .stepBack, .small: .smallKey, .smallFelt: .smallKey,
            .none: nil,
        ]
        XCTAssertEqual(Set(moments.keys), Set(BBKeySound.allCases))
        for (level, moment) in moments { XCTAssertEqual(SoundEffects.moment(for: level), moment, level.rawValue) }

        let effects = engine()
        let table: [(BBKeySound, SoundEffect, [MomentHaptic])] = [
            (.big, .uiNext, [.medium]), (.choice, .uiTap, [.light]), (.back, .uiBack, [.light]),
            (.small, .uiSmall, [.none]), (.smallFelt, .uiSmall, [.none, .light]),
        ]
        for (level, sound, felt) in table {
            haptics = []
            clock.now += 5
            XCTAssertEqual(effects.key(level), .played, level.rawValue)
            XCTAssertEqual(effects.history.last?.sound, sound, level.rawValue)
            XCTAssertEqual(haptics, felt, level.rawValue)
        }
        haptics = []
        let before = effects.history.count
        XCTAssertNil(effects.key(.none))
        XCTAssertEqual(effects.history.count, before, "a .none key never reaches the engine")
        XCTAssertEqual(haptics, [])
    }

    func testKeysFollowTheSwitchAndStayFelt() {
        let effects = engine()
        on = false
        XCTAssertEqual(effects.key(.big), .switchedOff)
        XCTAssertEqual(haptics, [.medium], "Sound effects off: no click, the haptic stays")
        // Fixtures and tests: silent.
        XCTAssertEqual(SoundEffects.silent.key(.choice), .silenced)
    }

    func testTheSmallKeyNeverMachineGuns() {
        let effects = engine()
        XCTAssertEqual(effects.key(.small), .played)
        clock.now += 0.03
        XCTAssertEqual(effects.key(.small), .rateLimited, "a drum roll is thinned")
        clock.now += 0.05
        XCTAssertEqual(effects.key(.smallFelt), .played, "a fast double tap clicks twice")
        XCTAssertEqual(SoundEffect.uiSmall.minimumGap, 0.07)
        XCTAssertEqual(SoundEffect.uiSmall.maxCopies, 2)
        XCTAssertFalse(SoundEffect.uiSmall.leadsCoach, "a click never holds the coach back")
        XCTAssertEqual(SoundEffect.uiSmall.fileName, "ui_small.caf")
    }

    // MARK: no doubles

    /// The four clicks come from the shared key styles. A hand-made cue of one of them is allowed only where no
    /// shared style is involved (a gesture, a system control, a decision taken at the tap); each is listed here.
    func testHandMadeClicksStayWhereNoKeyStyleIs() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let allowed: [String: Int] = [
            "Features/Onboarding/SetupBody.swift": 1,          // the body map's spatial tap
            "Features/Onboarding/SetupPact.swift": 2,          // the paper's tap; the terms line's text links
            "Features/Cardio/CardioWorkbenchView.swift": 1,    // "Done with cardio": finish or confirm, known at the tap
            "Features/Plan/PlanEditing.swift": 2,              // the List row's borderless ✕; the drag reorder (felt)
            "Features/Plan/PlanTuneList.swift": 3,             // b34 List rows: the card's tap, SWAP IN and a time step
            "Features/Plan/PlanSurface.swift": 1,              // the session card's tap
            "Features/Log/LogSurface.swift": 1,                // the day card's tap
            "Screens/CardsScreen.swift": 1,                    // the preset Menu's primary action
            "Services/Rest/RestSession.swift": 1,              // the rest's last three seconds (not a key)
        ]
        let pattern = try NSRegularExpression(pattern: #"\.(cue|touch)\(\s*\.(choiceTapped|stepForward|stepBack|smallKey)\b"#)
        var found: [String: Int] = [:]
        let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for file in files where file.pathExtension == "swift" {
            let path = String(file.path.dropFirst(app.path.count + 1))
            guard !path.hasPrefix("AppTests/"), !path.hasPrefix("AdminTests/"), !path.hasPrefix("ShellTests/") else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            let hits = pattern.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
            if hits > 0 { found[path] = hits }
        }
        XCTAssertFalse(files.isEmpty, "the app's sources are next to the tests")
        XCTAssertEqual(found, allowed, "a key style already clicks: mark the key with .bbKeySound instead of cueing by hand")
    }
}
