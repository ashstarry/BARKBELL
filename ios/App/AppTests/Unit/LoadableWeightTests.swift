// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
import BarkbellData
import OpenGymCore
import SwiftData
@testable import BARKBELL

final class LoadableWeightTests: XCTestCase {
    func testGrid() {
        let rows: [(Double, MassUnit, Double)] = [(44.09,.lb,45),(30,.lb,45),(97.3,.lb,95),(98.2,.lb,100),(203.9,.lb,205),(21.2,.kg,20),(43.4,.kg,42.5),(61,.kg,60)]
        for (raw,unit,expected) in rows { XCTAssertEqual(LoadableWeight.barbell(raw, unit: unit), expected) }
    }
    @MainActor func testStarterWeek() throws {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let store = try TrainingStore(container: db, cards: CardStore(container: db))
        for unit in MassUnit.allCases {
            var setup = try store.existingSetup()
            setup.weightUnit = unit.rawValue
            for day in try store.previewWeek(setup) {
                for move in day.exercises {
                    let value = Mass.kilograms(move.kg).value(in: unit)
                    print("STARTER", unit.rawValue, move.id, value)
                    XCTAssertEqual(value * 2, (value * 2).rounded(), accuracy: 1e-8)
                }
            }
        }
    }

    // MARK: FIXLIST-001 items 4 and 5 — the user's plates in both units, and whose bar the Settings bar is.

    /// A finished setup in `unit` (gym, every bar); returns the store and its container.
    @MainActor private func gym(_ unit: String) throws -> (ModelContainer, TrainingStore) {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let store = try TrainingStore(container: db, cards: CardStore(container: db))
        var setup = try store.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.weightUnit = unit
        store.chooseVenue("gym", in: &setup)
        try store.completeSetup(setup)
        return (db, store)
    }

    @MainActor private func edit(_ db: ModelContainer, _ change: (UserProfile) -> Void) throws {
        let ctx = ModelContext(db)
        let profile = try XCTUnwrap(ctx.fetch(FetchDescriptor<UserProfile>()).first)
        change(profile)
        try ctx.save()
    }

    private func lb(_ value: Double) -> Double { Mass.pounds(value).kilograms }

    @MainActor func testCustomPoundPlates() throws {
        let (db, store) = try gym("lb")
        // Never changed: the standard pound rack, and the same plate lines the calculator gave before.
        XCTAssertEqual(try store.poundPlateSizes(), [45, 35, 25, 10, 5, 2.5])
        let before = PlateCalculator(PlateInventory(.lb))
        for total in [135.0, 140, 185, 227.5, 315] {
            let row = try XCTUnwrap(store.plates(kg: lb(total), exerciseID: "0025"))
            XCTAssertEqual(row, before.row(kind: .pairs, total: .pounds(total), base: .pounds(45)), "\(total) lb")
        }
        XCTAssertEqual(try store.plates(kg: lb(140), exerciseID: "0025")?.stack.plates, [.pounds(45), .pounds(2.5)])

        // The user owns only 45s, 25s and 10s.
        try store.setPoundPlateSizes([10, 45, 25, 45])
        XCTAssertEqual(try store.poundPlateSizes(), [45, 25, 10])
        let line = try XCTUnwrap(store.plates(kg: lb(185), exerciseID: "0025"))
        XCTAssertEqual(line.perSide, .pounds(70))
        XCTAssertEqual(line.stack.plates, [.pounds(45), .pounds(25)])
        XCTAssertEqual(line.stack.missing.value(in: .lb), 0, accuracy: 1e-9)
        // 140 lb needs a 2.5 the user does not have: 45 a side, 2.5 short.
        let short = try XCTUnwrap(store.plates(kg: lb(140), exerciseID: "0025"))
        XCTAssertEqual(short.stack.plates, [.pounds(45)])
        XCTAssertEqual(short.stack.missing.value(in: .lb), 2.5, accuracy: 1e-9)
        // A sled takes both plates of a pair on its one stack.
        XCTAssertEqual(try store.plates(kg: lb(90), exerciseID: "0739")?.stack.plates, [.pounds(45), .pounds(45)])

        // Kept across a relaunch and a backup round trip; the kg set is untouched and still used in kg.
        XCTAssertEqual(try TrainingStore(container: db, cards: CardStore(container: db)).poundPlateSizes(), [45, 25, 10])
        let restored = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(try BarkbellBackup.export(from: db), into: restored)
        XCTAssertEqual(try TrainingStore(container: restored, cards: CardStore(container: restored)).poundPlateSizes(), [45, 25, 10])
        XCTAssertEqual(try ModelContext(db).fetch(FetchDescriptor<UserProfile>()).first?.plateSizesKg, [20, 15, 10, 5, 2.5, 1.25])
        try edit(db) { $0.setUnits("kg") }
        XCTAssertEqual(try store.plates(kg: 62.5, exerciseID: "0025")?.stack.plates, [.kilograms(20), .kilograms(1.25)])

        // Refused sizes change nothing; an empty set is "bar only".
        XCTAssertThrowsError(try store.setPoundPlateSizes([45, 0])) { XCTAssertEqual($0 as? TrainingError, .invalidInput) }
        XCTAssertThrowsError(try store.setPoundPlateSizes([45, 2.4])) { XCTAssertEqual($0 as? TrainingError, .invalidInput) }
        XCTAssertThrowsError(try store.setPoundPlateSizes([.nan])) { XCTAssertEqual($0 as? TrainingError, .invalidInput) }
        XCTAssertEqual(try store.poundPlateSizes(), [45, 25, 10])
        try store.setPoundPlateSizes([])
        XCTAssertEqual(try store.poundPlateSizes(), [])
        try edit(db) { $0.setUnits("lb") }
        XCTAssertEqual(try store.plates(kg: lb(135), exerciseID: "0025")?.stack.plates, [])
    }

    @MainActor func testNextLoadableWeightUsesTheUsersPlates() throws {
        let (db, store) = try gym("lb")
        func next(_ pounds: Double, _ id: String = "0025", up: Bool = true) throws -> Double? {
            try store.nextLoadableWeight(from: lb(pounds), exerciseID: id, up: up).map { Mass.kilograms($0).value(in: .lb) }
        }
        // Standard pound rack: the 2.5s make 5-lb steps on a bar.
        XCTAssertEqual(try XCTUnwrap(next(135)), 140, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(next(135, up: false)), 130, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(next(0)), 45, accuracy: 1e-6)  // the empty bar
        XCTAssertNil(try next(45, up: false))  // nothing lighter than the bar
        // Only 45s, 25s and 10s: up from 135 (45 a side) is 145 (25 + 25 a side), down is 125 (four 10s a side).
        try store.setPoundPlateSizes([45, 25, 10])
        XCTAssertEqual(try XCTUnwrap(next(135)), 145, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(next(135, up: false)), 125, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(next(45)), 65, accuracy: 1e-6)  // one 10 a side
        // A loaded weight is always one the calculator can build without a shortfall.
        var total = 45.0
        for _ in 0..<40 {
            total = try XCTUnwrap(next(total))
            let row = try XCTUnwrap(store.plates(kg: lb(total), exerciseID: "0025"))
            XCTAssertEqual(row.stack.missing.value(in: .lb), 0, accuracy: 1e-9, "\(total) lb")
        }
        // Dumbbells are not plate-loaded: their own step, whatever the plates.
        let bell = try XCTUnwrap(next(50, "0289"))
        try store.setPoundPlateSizes([45])
        XCTAssertEqual(try XCTUnwrap(next(50, "0289")), bell, accuracy: 1e-9)
        XCTAssertGreaterThan(bell, 50)
        let movement = try XCTUnwrap(store.catalogue["0289"]?.movement)
        XCTAssertEqual(LoadableWeight.kilograms(lb(bell), for: movement, unit: .lb), lb(bell), accuracy: 1e-9)

        // Kilograms: the user's kg set, the same way. Without 2.5s and 1.25s a bar moves in 10-kg steps.
        try edit(db) { $0.setUnits("kg") }
        XCTAssertEqual(try XCTUnwrap(store.nextLoadableWeight(from: 60, exerciseID: "0025")), 62.5, accuracy: 1e-9)
        try edit(db) { $0.plateSizesKg = [20, 10, 5] }
        XCTAssertEqual(try XCTUnwrap(store.nextLoadableWeight(from: 60, exerciseID: "0025")), 70, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(store.nextLoadableWeight(from: 60, exerciseID: "0025", up: false)), 50, accuracy: 1e-9)
        XCTAssertNil(try store.nextLoadableWeight(from: 60, exerciseID: "no-such-move"))
    }

    @MainActor func testBarWeightSettingLeavesSpecialBarsAlone() throws {
        let (db, store) = try gym("lb")
        func side(_ pounds: Double, _ id: String) throws -> Double {
            try XCTUnwrap(store.plates(kg: lb(pounds), exerciseID: id)).perSide.value(in: .lb)
        }
        // Settings bar = 35 lb (stored in kg, as the Settings picker stores it).
        try edit(db) { $0.barKg = TrainingPanel.barKg(for: 35, unit: "lb") }
        XCTAssertEqual(try side(135, "0025"), 50, accuracy: 1e-6)  // barbell: 35-lb bar
        XCTAssertEqual(try side(135, "0636"), 50, accuracy: 1e-6)  // olympic barbell: the same bar
        XCTAssertEqual(try side(65, "0447"), 20, accuracy: 1e-6)  // EZ bar keeps its 25 lb
        XCTAssertEqual(try side(155, "0811"), 50, accuracy: 1e-6)  // trap bar keeps its 55 lb
        XCTAssertEqual(try side(60, "0748"), 20, accuracy: 1e-6)  // Smith bar keeps its 20 lb
        // The next loadable weight starts from the same bars.
        XCTAssertEqual(
            Mass.kilograms(try XCTUnwrap(store.nextLoadableWeight(from: 0, exerciseID: "0447"))).value(in: .lb), 25,
            accuracy: 1e-6)
        XCTAssertEqual(
            Mass.kilograms(try XCTUnwrap(store.nextLoadableWeight(from: 0, exerciseID: "0025"))).value(in: .lb), 35,
            accuracy: 1e-6)
        // The standard setting (20 = "the unit's standard bar") gives every bar its own standard weight.
        try edit(db) { $0.barKg = 20 }
        XCTAssertEqual(try side(135, "0025"), 45, accuracy: 1e-6)
        XCTAssertEqual(try side(65, "0447"), 20, accuracy: 1e-6)
        // Kilograms: a 15-kg bar setting moves the barbell only.
        try edit(db) { $0.setUnits("kg"); $0.barKg = 15 }
        let kg = { (total: Double, id: String) throws -> Double in
            try XCTUnwrap(store.plates(kg: total, exerciseID: id)).perSide.value(in: .kg)
        }
        XCTAssertEqual(try kg(55, "0025"), 20, accuracy: 1e-9)
        XCTAssertEqual(try kg(30, "0447"), 10, accuracy: 1e-9)  // EZ 10 kg
        XCTAssertEqual(try kg(65, "0811"), 20, accuracy: 1e-9)  // trap 25 kg
        XCTAssertEqual(try kg(29, "0748"), 10, accuracy: 1e-9)  // Smith 9 kg
    }
}
