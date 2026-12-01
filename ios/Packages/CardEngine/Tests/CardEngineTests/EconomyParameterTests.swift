// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import Foundation
import XCTest

final class EconomyParameterTests: XCTestCase {
    func testMilestoneBankAndRestoredLedgerUseTheSameSchedule() throws {
        let catalog = try CardCatalog()
        let empty = try Deck(ids: [], collection: CardCollection(), catalog: catalog)
        for (schedule, reasons): (WorkoutPackSchedule, [PackReason]) in [
            (.standard, [.quarter, .sixtyPercent, .complete]),
            (.init(firstProgress: nil, secondProgress: 0.60), [.sixtyPercent, .complete]),
            (.init(firstProgress: nil, secondProgress: nil), [.complete])
        ] {
            var ledger = RewardLedger(schedule: schedule), rng = Seeded(1)
            let id = UUID()
            var w = session(6)
            var banked: [PackReason] = []
            let c = schedule.completion
            for (fraction, reason): (Double, PackReason?) in [(0.19,nil),(0.20,.quarter),(0.59,nil),(0.60,.sixtyPercent),(c-0.01,nil),(c,.complete)] {
                w.completionFraction = fraction
                let fresh = reason.map { reasons.contains($0) ? [$0] : [] } ?? []
                banked += fresh
                let preview = PackProgress(w, schedule: schedule)
                XCTAssertEqual(preview.milestones, banked)
                XCTAssertEqual(preview.locked, fraction >= 0.20)
                XCTAssertEqual(ledger.recordProgress(id: id, score: ScoreEngine.score(w, deck: empty)), fresh)
                ledger = try JSONDecoder().decode(RewardLedger.self, from: JSONEncoder().encode(ledger))
            }
            XCTAssertEqual(ledger.settle(id: id, score: ScoreEngine.score(w,deck:empty), exit:.finished, using:&rng).map(\.reason), reasons)
        }
    }

    func testCopyThresholdsAndLegacySave() throws {
        let catalog = try CardCatalog(), copy = CardCopy(id: "041")
        for limits in [StarThresholds.standard, .init(two:4,three:10), .init(two:5,three:12)] {
            var binder = CardCollection(starThresholds: limits)
            for n in 0...(limits.three+1) {
                let row = binder.progress(copy.id)
                let star: Star? = n == 0 ? nil : n < limits.two ? .one : n < limits.three ? .two : .three
                XCTAssertEqual(row.star, star)
                let next = n == 0 ? 1 : n < limits.two ? limits.two : n < limits.three ? limits.three : nil
                XCTAssertEqual(row.copiesToNextStar, next.map { $0 - n })
                XCTAssertEqual(binder.binderCopies, min(n, limits.three))
                XCTAssertEqual(binder.maxStarCards, n >= limits.three ? 1 : 0)
                let floor = n == 0 ? 0 : n < limits.two ? 1 : n < limits.three ? limits.two : limits.three
                XCTAssertEqual(binder.available(copy), n - floor)
                if let star { XCTAssertEqual(try Deck(ids:[copy.id],collection:binder,catalog:catalog).cards.first?.star, star) }
                try binder.receive(copy,catalog:catalog)
                binder = try JSONDecoder().decode(CardCollection.self, from: JSONEncoder().encode(binder))
            }
        }
        let old = Data(#"{"counts":{"041":3},"foils":{},"foilHistory":[],"misses":0,"starterGranted":false,"holds":[],"reservedPayments":[],"appliedClaims":[]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(CardCollection.self, from: old).progress("041").star,.two)
    }
}
