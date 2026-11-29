// SPDX-License-Identifier: AGPL-3.0-only
import AVFAudio
import CoachDirector
import XCTest
@testable import BARKBELL

@MainActor final class VoiceAssetTests: XCTestCase {
    func testSelectedClipAndMissingFile() throws {
        let pack = try XCTUnwrap(LocalCoachState.pack)
        func file(_ id: String, _ language: Language, _ form: Address) -> URL? {
            let line = pack.lines.first { $0.id == id }
            return line?.clipStem(language: language, address: form).flatMap(CoachAudio.file)
        }
        XCTAssertTrue(try XCTUnwrap(file("mack.chill.cry.001",.en,.neutral)).path.hasSuffix("Content/starter/mack/en/mack.chill.cry.001.en.m4a"))
        for form in [Address.male,.female] {
            XCTAssertTrue(try XCTUnwrap(file("rocco.chill.cry.002",.es,form)).path.hasSuffix(".es.\(form.rawValue).m4a"))
        }
        XCTAssertNil(file("rocco.chill.cry.002",.es,Address(rawValue:"unknown") ?? .neutral))
        let silent = try XCTUnwrap(pack.lines.first { $0.audioStem == nil })
        XCTAssertNil(file(silent.id,.en,.neutral))
        XCTAssertNil(CoachAudio.file("audio/mack/en/absent.en.m4a"))
        // TASK-013: a clip outside the starter set is not in the app; it arrives with the coach's full pack.
        XCTAssertNil(VoiceLibrary(starterRoot: VoiceLibrary.shared.starterRoot,
                                  packsRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
            .url(forStem: "audio/mack/en/mack.chill.cry.003.en"))
    }

    func testNotificationInventoryAndRotation() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        var seen = Set<String>()
        for coach in Coach.allCases {
            for key in ["rest_done","overtime","nudge"] {
                for lang in Language.allCases {
                    for take in [1,2,3,1] {
                        let expected = "\(coach.rawValue).\(key).\(take).\(lang.rawValue).caf"
                        let name = RestNotifications.nextSound(coach: coach.rawValue, key: key, language: lang.rawValue, defaults: defaults)
                        XCTAssertEqual(name,expected)
                        let library = try XCTUnwrap(FileManager.default.urls(for:.libraryDirectory,in:.userDomainMask).first)
                        XCTAssertTrue(FileManager.default.fileExists(atPath: library.appendingPathComponent("Sounds/" + expected).path))
                        seen.insert(expected)
                    }
                }
            }
        }
        XCTAssertEqual(seen.count,72)
    }

    func testActualPlayerSwitchesWithVisibleLine() async throws {
        let all = try XCTUnwrap(LocalCoachState.pack)
        // Silent player (volume zero): the test checks routing and the session, never the speaker.
        let audio = CoachAudio(muted: true)
        defer { audio.stop() }
        for coach in [Coach.mack,.vera] {
            for lang in Language.allCases {
                var settings = CoachSettings()
                settings.coach = coach
                settings.language = lang
                settings.address = .female
                // TASK-013: a scenario of the built-in starter set (low sleep), so no pack has to be downloaded.
                let selected = try XCTUnwrap(all.lines.first { $0.id == "\(coach.rawValue).chill.lowsleep.001" && $0.audioStem != nil })
                let data = try JSONSerialization.jsonObject(with: JSONEncoder().encode(selected))
                let pack = try LinePack.load(JSONSerialization.data(withJSONObject: ["version":1,"lines":[data]]))
                var director = CoachDirector(pack:pack, settings:settings, clock:Date.init, random:SystemRandomNumberGenerator(), hasClip:{ CoachAudio.file($0) != nil })
                let moment = try XCTUnwrap(director.handle(.sleepPrompt(minutes: 280)))
                audio.play(moment)
                await audio.waitForTransition()
                let url = try XCTUnwrap(audio.playingURL)
                XCTAssertTrue(url.path.contains("/\(coach.rawValue)/\(lang.rawValue)/\(moment.line.id)."))
                XCTAssertTrue(url.path.contains("/Content/starter/"), url.path)
                XCTAssertEqual(audio.muted, true)
                XCTAssertTrue(AVAudioSession.sharedInstance().categoryOptions.contains(.duckOthers))
                audio.stop()
                await audio.waitForTransition()
                XCTAssertNil(audio.playingURL)
                print("PLAYER \(moment.line.id) \(lang.rawValue) \(url.lastPathComponent)")
            }
        }
    }
}
