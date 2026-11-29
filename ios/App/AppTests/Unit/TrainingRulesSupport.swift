// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// A headphone route the test switches by hand.
final class FakeAudioRoute: AudioRouteProbe {
    var connected = false
    func headphonesConnected() -> Bool { connected }
}

/// A home gym with a plan signed in November 2026 (local time; the suite runs in America/Los_Angeles).
/// Day numbers are November dates (Mon 2, Tue 3, Wed 4 … Mon 30; 31 = Tue 1 December).
@MainActor final class RulesGym {
    final class Clock { var date = Date() }
    let db: ModelContainer
    let cards: CardStore
    let store: TrainingStore
    let clock = Clock()
    let route = FakeAudioRoute()
    let calendar = Calendar.current

    init(days: [Int] = [1, 3, 5], pactDay: Int = 2, db existing: ModelContainer? = nil, setUp: Bool = true) throws {
        db = try existing ?? BarkbellStore.makeContainer(inMemory: true)
        clock.date = Self.date(pactDay, 7, calendar: .current)
        let clock = self.clock
        cards = try CardStore(container: db, seed: 77, now: { clock.date })
        store = try TrainingStore(container: db, cards: cards, now: { clock.date }, audioRoute: route)
        guard setUp else { return }
        var setup = try store.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.trainingDays = days
        setup.cardioPreference = "none"
        store.chooseVenue("home", in: &setup)
        try store.completeSetup(setup)
    }

    static func date(_ day: Int, _ hour: Int, _ minute: Int = 0, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }
    func date(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date { Self.date(day, hour, minute, calendar: calendar) }
    func day(_ n: Int) -> Date { calendar.startOfDay(for: date(n)) }

    /// Move the clock and run the day's refresh, as the app does when it becomes active.
    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) throws {
        clock.date = date(day, hour, minute)
        try store.refreshDay()
    }

    /// A 20-minute quick workout (six working sets), ended with "finish" after 15 minutes: all six are filled from
    /// the plan, so it is complete, valid and a streak day.
    @discardableResult func train(on day: Int? = nil, hour: Int = 18) throws -> UUID {
        if let day { clock.date = date(day, hour) }
        try store.startQuick(minutes: 20)
        clock.date.addTimeInterval(15 * 60)
        return try store.finish(.completed)
    }

    var streak: Int { (try? ModelContext(db).fetch(FetchDescriptor<StreakState>()).first?.currentDays) ?? 0 }
    var longest: Int { (try? ModelContext(db).fetch(FetchDescriptor<StreakState>()).first?.longestDays) ?? 0 }
    var state: StreakState? { try? ModelContext(db).fetch(FetchDescriptor<StreakState>()).first }

    func rows(on n: Int) throws -> [PlannedWorkout] {
        let target = day(n)
        return try ModelContext(db).fetch(FetchDescriptor<PlannedWorkout>()).filter {
            calendar.isDate($0.day, inSameDayAs: target)
        }
    }

    func ledger() throws -> DayLedger { try XCTUnwrap(store.dayLedger()) }

    func packs(_ reason: PackReason) throws -> [CardPack] {
        try ModelContext(db).fetch(FetchDescriptor<CardPack>()).filter { $0.source == reason.rawValue }
    }
}
