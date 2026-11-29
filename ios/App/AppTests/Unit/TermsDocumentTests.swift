// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
@testable import BARKBELL

/// The Terms of Use the app carries (docs/14): both languages complete, no unfinished placeholders, and the points
/// the pact makes in the coaches' voice written out formally.
final class TermsDocumentTests: XCTestCase {
    func testBundledTermsAreCompleteInBothLanguages() throws {
        let document = try XCTUnwrap(TermsDocument.bundled, "Terms.json is missing or does not decode")
        XCTAssertGreaterThanOrEqual(document.version, 1)
        XCTAssertNotNil(ISO8601DateFormatter().date(from: document.updated + "T00:00:00Z"), "updated is an ISO date")
        XCTAssertEqual(document.en.sections.count, document.es.sections.count)
        XCTAssertEqual(document.en.summary.count, document.es.summary.count)
        for text in [document.en, document.es] {
            let all = text.summary + text.sections.flatMap { [$0.title] + $0.paragraphs }
            XCTAssertFalse(all.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty })
            // (Spanish capitals say "TODOS": only brackets and the English marker count.)
            XCTAssertFalse(all.contains { $0.contains("[") || $0.contains("]") || $0.contains("TODO:") }, "an unfinished placeholder")
        }
        for (en, es) in zip(document.en.sections, document.es.sections) {
            XCTAssertEqual(en.paragraphs.count, es.paragraphs.count, en.title)
        }
    }

    /// What the pact says in the coaches' voice is in the Terms in plain words (founder, 2026-11-27).
    func testTheTermsRestateThePactsSafetyPoints() throws {
        let english = try XCTUnwrap(TermsDocument.bundled).en.sections.flatMap(\.paragraphs).joined(separator: " ")
        for phrase in ["THE APP DOES NOT PROVIDE MEDICAL ADVICE", "Consult your physician", "stop immediately",
                       "VOLUNTARILY AND AT YOUR OWN RISK", "fictional characters", "WITHOUT WARRANTY OF ANY KIND",
                       "IN NO EVENT, UNLESS REQUIRED BY APPLICABLE LAW, SHALL WE",
                       "YOU WAIVE ANY CLAIM AGAINST US", "complete exclusion of all civil liability"] {
            XCTAssertTrue(english.contains(phrase), "missing: " + phrase)
        }
    }

    func testAcceptanceIsRecordedWithItsVersionAndDate() {
        let defaults = UserDefaults(suiteName: "terms-tests-\(UUID().uuidString)")!
        XCTAssertNil(TermsAcceptance.accepted(defaults: defaults))
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        TermsAcceptance.record(version: 3, at: moment, defaults: defaults)
        XCTAssertEqual(TermsAcceptance.accepted(defaults: defaults)?.version, 3)
        XCTAssertEqual(TermsAcceptance.accepted(defaults: defaults)?.at, moment)
    }
}

/// Test and screenshot launches are silent outside the app too: a notification scheduled then has no sound.
@MainActor final class QuietLaunchTests: XCTestCase {
    func testAQuietLaunchSchedulesNotificationsWithoutSound() async {
        let message = CoachMessage(kind: .nudge, coach: "mack", line: "Roster says today.", mood: .impatient)
        var messenger = CoachMessenger(capability: false, avatar: { _ in nil })
        messenger.quiet = false
        let loud = await messenger.content(message)
        XCTAssertNotNil(loud.content.sound)
        messenger.quiet = true
        let quiet = await messenger.content(message)
        XCTAssertNil(quiet.content.sound)
        XCTAssertEqual(quiet.content.title, loud.content.title)
        XCTAssertEqual(quiet.content.body, loud.content.body)
    }
}
