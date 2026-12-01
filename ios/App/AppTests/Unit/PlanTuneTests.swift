// SPDX-License-Identifier: AGPL-3.0-only
import OpenGymCore
import XCTest

@testable import BARKBELL

/// b34: the words and list rows of the plan's TUNE IT sheet and linked pairs (`PlanTuneWords`, `PlanListRow`).
final class PlanTuneTests: XCTestCase {
    private let english = PlanTuneWords(copy: TrainingCopy(locale: Locale(identifier: "en_US")), locale: Locale(identifier: "en_US"))
    private let spanish = PlanTuneWords(copy: TrainingCopy(locale: Locale(identifier: "es_US")), locale: Locale(identifier: "es_US"))

    func testClock() {
        XCTAssertEqual(PlanTuneWords.clock(90), "1:30")
        XCTAssertEqual(PlanTuneWords.clock(30), "0:30")
        XCTAssertEqual(PlanTuneWords.clock(0), "0:00")
        XCTAssertEqual(PlanTuneWords.clock(125), "2:05")
    }

    func testRestAndGapStepThroughTheirChoicesAndWrap() {
        let rest = TrainingStore.supersetRestChoices
        XCTAssertEqual(PlanTuneWords.next(after: 90, in: rest), 120)
        XCTAssertEqual(PlanTuneWords.next(after: 180, in: rest), 45, "the last choice wraps to the first")
        XCTAssertEqual(PlanTuneWords.next(after: 100, in: rest), 120, "a rest off the list goes to the next one up")
        XCTAssertEqual(PlanTuneWords.next(after: 999, in: rest), 45)
        let gap = TrainingStore.supersetGapChoices
        XCTAssertEqual(PlanTuneWords.next(after: 30, in: gap), 15)
        XCTAssertEqual(PlanTuneWords.next(after: 15, in: gap), 0, "no reset is one of the choices")
        XCTAssertEqual(PlanTuneWords.next(after: 0, in: gap), 45)
        XCTAssertEqual(PlanTuneWords.next(after: 60, in: gap), 30)
    }

    func testRiskReasonJoinsThePiecesInOrderWithACapitalFirst() {
        XCTAssertEqual(english.riskReason(SupersetRisk(heavyBarbell: true)), "Two heavy barbell lifts.")
        XCTAssertEqual(english.riskReason(SupersetRisk(sameMuscle: true)), "Same muscle.")
        XCTAssertEqual(english.riskReason(SupersetRisk(sameMuscle: true, lowerBack: true)), "Same muscle, both on the lower back.")
        XCTAssertEqual(english.riskReason(SupersetRisk(heavyBarbell: true, sameMuscle: true, lowerBack: true)),
                       "Two heavy barbell lifts, same muscle, both on the lower back.")
        XCTAssertEqual(spanish.riskReason(SupersetRisk(lowerBack: true)), "Los dos cargan la zona lumbar.")
        XCTAssertEqual(english.riskReason(SupersetRisk()), "")
    }

    func testDropChainInTheUsersUnit() {
        XCTAssertEqual(PlanTuneWords.chain(mainKg: 100 * 0.453_592_37, dropKg: [80 * 0.453_592_37, 65 * 0.453_592_37], unit: .lb),
                       "100 → 80 → 65 lb")
        XCTAssertEqual(PlanTuneWords.chain(mainKg: 50, dropKg: [40], unit: .kg), "50 → 40 kg")
        XCTAssertEqual(english.dropLine(drops: 2, percent: 20, chain: "100 → 80 → 65 lb"),
                       "After your last set: 2 drops, no rest, each about 20% lighter — 100 → 80 → 65 lb.")
        XCTAssertEqual(english.dropLine(drops: 1, percent: 15, chain: "100 → 85 lb"),
                       "After your last set: 1 drop, no rest, about 15% lighter — 100 → 85 lb.")
        XCTAssertEqual(PlanTuneWords.finisherHint(2), " · ↘ ×2")
        XCTAssertEqual(PlanTuneWords.finisherHint(0), "")
    }

    func testLinesAreCutAroundTheirTime() {
        let pair = english.around("plan.tune.pairLine", "Leg extension", "leg curl")
        XCTAssertEqual(pair.before, "Leg extension, then leg curl, no rest. Rest ")
        XCTAssertEqual(pair.after, " after each round.")
        let keep = english.around("superset.keepGap")
        XCTAssertEqual(keep.before + "0:30" + keep.after, "Keeping it? Then 0:30 between them to reset — form first.")
        XCTAssertEqual(english.inline("lever leg extension", first: true), "Lever leg extension")
        XCTAssertEqual(english.inline("lever lying leg curl", first: false), "lever lying leg curl")
    }

    func testGroupLinesSitAfterTheirLastMoveAndDragsMapToMoves() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let rows = PlanListRow.rows([a, b, c, d], pairs: [c])
        XCTAssertEqual(rows, [.move(index: 0, id: a), .move(index: 1, id: b), .move(index: 2, id: c), .pair(after: c),
                              .move(index: 3, id: d)])
        // Without a group the rows are the moves, as before b34.
        XCTAssertEqual(PlanListRow.rows([a, b], pairs: []), [.move(index: 0, id: a), .move(index: 1, id: b)])
        // Drag d (row 4) to the top: moves offset 3 → 0.
        XCTAssertEqual(PlanListRow.moveOffsets(IndexSet(integer: 4), 0, in: rows)?.0, IndexSet(integer: 3))
        XCTAssertEqual(PlanListRow.moveOffsets(IndexSet(integer: 4), 0, in: rows)?.1, 0)
        // Drag a (row 0) below the group's line (row 4): after c among the moves.
        XCTAssertEqual(PlanListRow.moveOffsets(IndexSet(integer: 0), 4, in: rows)?.1, 3)
        // Drag a to the very end.
        XCTAssertEqual(PlanListRow.moveOffsets(IndexSet(integer: 0), 5, in: rows)?.1, 4)
        // The line itself never moves.
        XCTAssertNil(PlanListRow.moveOffsets(IndexSet(integer: 3), 0, in: rows))
    }
}
