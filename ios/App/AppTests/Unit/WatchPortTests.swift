// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import SwiftData
import CoachDirector
import WatchLink
import WatchLinkLab
import XCTest

@testable import BARKBELL

/// WATCH-002: the real store behind the watch protocol. The conformance suite first, then what it cannot check.
@MainActor final class WatchPortTests: XCTestCase {
    final class Clock {
        var date: Date
        init(_ date: Date) { self.date = date }
    }

    /// A gym with a running 40-minute quick workout (four exercises, three working sets each) and a port over it.
    struct Gym {
        let db: ModelContainer
        let cards: CardStore
        let store: TrainingStore
        let port: TrainingWatchPort
        let clock: Clock
        var bridge: PhoneBridge { PhoneBridge(port: port) }
    }

    /// Noon, local time, on a fixed day: the suite's two hours stay inside one day.
    static let noon: Date = {
        let day = Date(timeIntervalSince1970: 1_795_622_400)
        return Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
    }()

    static func open(_ db: ModelContainer, clock: Clock) throws -> Gym {
        let cards = try CardStore(container: db, seed: 34, now: { clock.date })
        let store = try TrainingStore(container: db, cards: cards, now: { clock.date })
        let port = TrainingWatchPort(store: store)
        port.clock = { [unowned port] in port.lastNow ?? clock.date }
        return Gym(db: db, cards: cards, store: store, port: port, clock: clock)
    }

    static func gym(
        directory: URL? = nil, unit: String = "kg", venue: String = "gym", start: Bool = true, cardio: String = "none"
    ) throws -> Gym {
        let db = try directory.map { try BarkbellStore.makeContainer(directory: $0) }
            ?? BarkbellStore.makeContainer(inMemory: true)
        let clock = Clock(noon)
        let gym = try open(db, clock: clock)
        var setup = try gym.store.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.trainingDays = Array(1...7)
        setup.cardioPreference = cardio
        setup.weightUnit = unit
        gym.store.chooseVenue(venue, in: &setup)
        try gym.store.completeSetup(setup)
        guard start else { return gym }
        // With a cardio finisher: today's planned workout (it carries the finisher); otherwise a 40-minute quick one.
        if cardio == "none" { try gym.store.startQuick(minutes: 40) } else { try gym.store.startToday() }
        // The suite needs the current exercise's next three open rows to be working sets: do its warm-ups first.
        if let entry = gym.store.active?.current {
            for row in entry.rows where row.isWarmup && row.completedAt == nil {
                try gym.store.logSet(row.id, kg: row.kg, reps: max(1, row.reps), confirmTypo: true)
            }
            try gym.store.endRest()
        }
        gym.port.invalidate()
        return gym
    }

    // MARK: 1. conformance

    /// The suite against four gyms: barbells with warm-ups (gym), dumbbells and machines (apartment), body weight
    /// only (home), and today's planned workout with its cardio finisher, so loads, unit choice, bodyweight rows and
    /// "cardio done" are all exercised.
    func testPortConformance() throws {
        for (venue, cardio) in [("gym", "none"), ("apartment", "none"), ("home", "none"), ("gym", "little")] {
            let report = PortConformance(makePort: {
                MainActor.assumeIsolated {
                    // A factory cannot throw; a gym that cannot be built stops the test here.
                    try! Self.gym(venue: venue, cardio: cardio).port
                }
            }).report()
            let venue = cardio == "none" ? venue : venue + "+cardio"
            for note in report.notes { print("conformance note [\(venue)]:", note) }
            for failure in report.failures { print("conformance failure [\(venue)]:", failure) }
            XCTAssertEqual(report.failures, [], venue)
            XCTAssertEqual(report.executed, PortConformance.checkNames, venue)
            print(
                "conformance [\(venue)]: \(report.executed.count) checks, \(report.failures.count) failures, "
                    + "\(report.notes.count) notes")
        }
    }

    // MARK: 2. what the suite cannot check

    private func command(
        _ gym: Gym, _ action: Action, row: Int?, at: Date, device: UUID, sequence: UInt64, predictionID: UUID? = nil
    ) -> Command {
        let s = gym.port.snapshot
        return Command(
            device: device, sequence: sequence, session: s.session, revision: s.revision, row: row, action: action,
            at: at, predictionID: predictionID)
    }

    private func logFirst(_ gym: Gym, device: UUID, sequence: UInt64, at: Date) throws -> (Command, Receipt) {
        let row = try XCTUnwrap(gym.port.snapshot.row)
        let c = command(gym, .log(weight: row.weight, amount: row.amount), row: row.id, at: at, device: device, sequence: sequence)
        let replies = gym.bridge.receive(.command(c), now: at)
        guard case .receipt(let receipt) = replies.first else { throw XCTSkip("no receipt") }
        return (c, receipt)
    }

    /// Device report 2026-11-29: on the wrist, GO NOW then LOG SET after an exercise's last set kept logging "the last
    /// set" and never reached the next exercise. Walk a whole workout the way the wrist does: log, wait out the rest,
    /// begin, log.
    func testTheWristWalksFromOneExerciseToTheNext() throws {
        let gym = try Self.gym()
        let device = UUID()
        var sequence: UInt64 = 0
        var at = Self.noon
        var trail: [String] = []
        var moves: [Int] = []
        for step in 0..<40 {
            let before = gym.port.snapshot
            guard let row = before.row, let move = before.currentMove else { break }
            if moves.last != move { moves.append(move) }
            sequence += 1
            at = at.addingTimeInterval(40)
            gym.clock.date = at
            let log = command(gym, .log(weight: row.weight, amount: row.amount), row: row.id, at: at, device: device, sequence: sequence)
            guard case .receipt(let logged) = gym.bridge.receive(.command(log), now: at).first else { return XCTFail("no receipt") }
            let after = gym.port.snapshot
            trail.append("step \(step) move \(move) row \(row.id) -> \(logged.outcome) next move \(String(describing: after.currentMove)) row \(String(describing: after.row?.id)) rest \(after.restEnd != nil)")
            XCTAssertEqual(logged.outcome, Verdict.accepted, trail.joined(separator: "\n"))
            XCTAssertNotEqual(after.row?.id, row.id, "the logged row is not offered again\n" + trail.joined(separator: "\n"))
            // The phone's logger is on the exercise the wrist just logged in (not left behind on a finished one).
            let live = try XCTUnwrap(gym.store.active)
            XCTAssertTrue(
                live.current?.rows.contains { $0.id == live.undoableSetID } == true,
                "the phone's logger follows the wrist's log\n" + trail.joined(separator: "\n"))
            guard let next = after.row, let end = after.restEnd else { continue }
            // GO NOW a little after the rest's end.
            sequence += 1
            at = end.addingTimeInterval(5)
            gym.clock.date = at
            let go = command(gym, .begin(stamp: at, deadline: end), row: next.id, at: at, device: device, sequence: sequence)
            guard case .receipt(let begun) = gym.bridge.receive(.command(go), now: at).first else { return XCTFail("no receipt") }
            XCTAssertEqual(begun.outcome, Verdict.accepted, "GO NOW on row \(next.id)\n" + trail.joined(separator: "\n"))
            XCTAssertEqual(gym.port.snapshot.row?.id, next.id, "GO NOW keeps the row it was pressed on")
            // Device run 2026-11-29 (paired simulators, phone on its logger): after an exercise's last set the phone
            // stayed on that finished exercise while the wrist went on. GO NOW on the next exercise's set takes the
            // phone's logger there.
            let phone = try XCTUnwrap(gym.store.active)
            XCTAssertEqual(
                phone.current?.id, phone.nextSet?.entryID,
                "the phone's logger shows the exercise of the set begun on the wrist\n" + trail.joined(separator: "\n"))
        }
        print(trail.joined(separator: "\n"))
        XCTAssertGreaterThanOrEqual(moves.count, 4, "the wrist reached every exercise: \(moves)\n" + trail.joined(separator: "\n"))
        XCTAssertTrue(gym.port.snapshot.allWorkLogged)
    }

    /// Device report 2026-11-29: after the wrist's GO NOW the phone kept no set clock (the rest ended, nothing timed the
    /// set) and the wrist got no window. GO now starts the set's window, the same whoever pressed it: the logger's
    /// clock (`setFrom`) and the wire's `setEnd`; a pause moves it on; the next log ends it.
    func testGoStartsTheSetWindowOnThePhoneAndTheWire() throws {
        let gym = try Self.gym()
        let device = UUID()
        let at = Self.noon.addingTimeInterval(30)
        gym.clock.date = at
        let (_, logged) = try logFirst(gym, device: device, sequence: 1, at: at)
        XCTAssertEqual(logged.outcome, .accepted)
        let resting = gym.port.snapshot
        let end = try XCTUnwrap(resting.restEnd)
        let window = try XCTUnwrap(resting.setEnd).timeIntervalSince(end)
        XCTAssertGreaterThan(window, 0)
        // GO NOW from the wrist halfway through the rest.
        let tap = end.addingTimeInterval(-20)
        gym.clock.date = tap
        let next = try XCTUnwrap(resting.row)
        let go = command(gym, .begin(stamp: tap, deadline: end), row: next.id, at: tap, device: device, sequence: 2)
        guard case .receipt(let begun) = gym.bridge.receive(.command(go), now: tap).first else { return XCTFail() }
        XCTAssertEqual(begun.outcome, .accepted)
        XCTAssertNil(gym.port.snapshot.restEnd)
        XCTAssertEqual(gym.port.snapshot.setEnd, tap.addingTimeInterval(window), "the wrist gets the window from GO")
        XCTAssertEqual(gym.store.active?.setFrom, tap, "the phone's logger clock runs from the wrist's GO")
        // A pause moves the window on by its length, as it does a rest.
        try gym.store.pauseWorkout()
        gym.clock.date = tap.addingTimeInterval(50)
        try gym.store.resumeWorkout()
        XCTAssertEqual(gym.store.active?.setFrom, tap.addingTimeInterval(50))
        // The next log ends it; the phone's own tap on the rest clock starts it the same way.
        gym.port.invalidate()
        let (_, second) = try logFirst(gym, device: device, sequence: 3, at: tap.addingTimeInterval(80))
        XCTAssertEqual(second.outcome, .accepted)
        XCTAssertNil(gym.store.active?.setFrom)
        let tapped = tap.addingTimeInterval(90)
        gym.clock.date = tapped
        try gym.store.endRest()
        XCTAssertEqual(gym.store.active?.setFrom, tapped)
        gym.port.invalidate()
        XCTAssertEqual(gym.port.snapshot.setEnd, tapped.addingTimeInterval(window))
    }

    /// Device report 2026-11-29: the wrist's cardio clock stood at 0:00. The snapshot carries where the running count
    /// started, so the wrist shows the phone's own count at any later moment; a pause stops it, a resume goes on.
    func testTheWristCountsTheCardioWithThePhone() throws {
        let gym = try Self.gym(cardio: "little")
        let start = Self.noon.addingTimeInterval(60)
        gym.clock.date = start
        let kind = try XCTUnwrap(gym.store.active?.suggestedCardio)
        try gym.store.beginCardio(kind: kind)
        gym.port.invalidate()
        let running = try XCTUnwrap(gym.port.snapshot.cardio)
        XCTAssertNotNil(running.runningSince)
        let later = start.addingTimeInterval(95)
        let rt = try XCTUnwrap(gym.store.active)
        XCTAssertEqual(running.elapsed(at: later), rt.cardioElapsedSeconds + 95, "the wrist counts with the phone")
        // Paused at 95 s: the wrist stands still there, however long it waits.
        gym.clock.date = later
        try gym.store.pauseCardio()
        gym.port.invalidate()
        let paused = try XCTUnwrap(gym.port.snapshot.cardio)
        XCTAssertNil(paused.runningSince)
        XCTAssertEqual(paused.elapsed(at: later.addingTimeInterval(600)), 95)
        // Resumed ten minutes later: on from 95.
        let resumed = later.addingTimeInterval(600)
        gym.clock.date = resumed
        try gym.store.resumeCardio()
        gym.port.invalidate()
        XCTAssertEqual(try XCTUnwrap(gym.port.snapshot.cardio).elapsed(at: resumed.addingTimeInterval(30)), 125)
    }

    private func temporaryStore() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("watchwire-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Left for the system's tmp cleanup: deleting an open store's files upsets SQLite.
        return url
    }

    /// Receipt and change are one save: a save that fails keeps neither (and the reply is held back so the watch
    /// retries); after a kill and relaunch both are there, and the replay changes nothing and returns the same receipt.
    func testReceiptAndChangeSurviveAKillTogether() throws {
        let folder = try temporaryStore()
        let device = UUID()
        let first = try Self.gym(directory: folder)
        let at = Self.noon.addingTimeInterval(60)
        let row = try XCTUnwrap(first.port.snapshot.row)

        // The disk refuses the save: no row change, no receipt, and the host's save step throws.
        first.cards.beforeSave = { throw CocoaError(.fileWriteOutOfSpace) }
        let (c, refused) = try logFirst(first, device: device, sequence: 1, at: at)
        XCTAssertEqual(refused.outcome, .rejected(.unavailable))
        XCTAssertThrowsError(try first.port.takeFailure())
        XCTAssertNil(first.port.receipt(device: device, sequence: 1))
        XCTAssertEqual(first.port.snapshot.moves.flatMap(\.rows).first { $0.id == row.id }?.status, .pending)
        first.cards.beforeSave = nil

        // The retry commits both together.
        let receipt = first.port.transact(c, now: at)
        XCTAssertEqual(receipt.outcome, .accepted)
        XCTAssertNoThrow(try first.port.takeFailure())
        let revision = first.port.snapshot.revision

        // "Kill": a new store and port over the same files.
        let second = try Self.open(BarkbellStore.makeContainer(directory: folder), clock: Clock(at))
        XCTAssertEqual(second.port.receipt(device: device, sequence: 1), receipt)
        XCTAssertEqual(second.port.snapshot.moves.flatMap(\.rows).first { $0.id == row.id }?.status, .logged)
        XCTAssertEqual(second.port.snapshot.revision, revision)
        let before = second.port.snapshot
        let replies = second.bridge.receive(.command(c), now: at.addingTimeInterval(30))
        XCTAssertEqual(replies.first, .receipt(receipt))
        XCTAssertEqual(second.port.snapshot, before)
        XCTAssertEqual(second.store.active?.entries.flatMap(\.rows).filter { $0.completedAt != nil && !$0.isWarmup }.count, 1)
    }

    /// The same command twice changes the store once and returns the identical receipt, also in one batch.
    func testDuplicateCommandAppliesOnce() throws {
        let gym = try Self.gym()
        let device = UUID()
        let at = Self.noon.addingTimeInterval(60)
        let (c, receipt) = try logFirst(gym, device: device, sequence: 1, at: at)
        let after = gym.port.snapshot
        let replies = gym.bridge.receive(.commands([c, c]), now: at.addingTimeInterval(5))
        guard case .settled(let receipts, let shown) = replies.first else { return XCTFail("\(replies)") }
        XCTAssertEqual(receipts, [receipt, receipt])
        XCTAssertEqual(shown, after)
        XCTAssertEqual(gym.store.active?.entries.flatMap(\.rows).filter { $0.completedAt != nil && !$0.isWarmup }.count, 1)
    }

    /// Ids are small, non-negative and stable across phone-side edits (log, add, undo, swap) and a restart; a removed
    /// row's id is never handed out again.
    func testIDsStableAcrossPhoneEditsAndRestart() throws {
        let folder = try temporaryStore()
        let gym = try Self.gym(directory: folder)
        func ids(_ port: TrainingWatchPort) -> [String: Int] {
            var out: [String: Int] = [:]
            for move in port.snapshot.moves {
                out["m:\(move.name)"] = move.id
                for (i, row) in move.rows.enumerated() { out["r:\(move.name):\(i)"] = row.id }
            }
            return out
        }
        let start = ids(gym.port)
        XCTAssertFalse(start.isEmpty)
        XCTAssertTrue(start.values.allSatisfy { $0 >= 0 })
        let allRows = gym.port.snapshot.moves.flatMap(\.rows).map(\.id)
        XCTAssertEqual(Set(allRows).count, allRows.count, "row ids unique")

        // Phone edits: log a set, add one, undo the log.
        let active = try XCTUnwrap(gym.store.active)
        let entry = try XCTUnwrap(active.current)
        let open = try XCTUnwrap(entry.rows.first { $0.completedAt == nil && !$0.isWarmup })
        try gym.store.logSet(open.id, kg: open.kg, reps: open.reps)
        try gym.store.addSet(entryID: entry.id)
        try gym.store.undoLastSet()
        let edited = ids(gym.port)
        for (key, value) in start { XCTAssertEqual(edited[key], value, key) }
        let added = Set(gym.port.snapshot.moves.flatMap(\.rows).map(\.id)).subtracting(allRows)
        XCTAssertEqual(added.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(added.first), try XCTUnwrap(allRows.max()))

        // Swap the last exercise: its rows go, the new exercise's rows get fresh ids.
        let last = try XCTUnwrap(gym.store.active?.entries.last)
        let removed = Set(try XCTUnwrap(gym.port.snapshot.moves.last).rows.map(\.id))
        let choice = try XCTUnwrap(gym.store.swapChoices(entryID: last.id).first)
        XCTAssertTrue(try gym.store.swap(entryID: last.id, to: choice.id, confirmed: true))
        let now = Set(gym.port.snapshot.moves.flatMap(\.rows).map(\.id))
        XCTAssertTrue(now.isDisjoint(with: removed), "a removed row's id is not handed out again")
        let fresh = now.subtracting(allRows).subtracting(added)
        XCTAssertFalse(fresh.isEmpty)
        XCTAssertTrue(fresh.allSatisfy { $0 > (added.first ?? 0) }, "fresh ids after a swap")
        let beforeRestart = ids(gym.port)

        // Restart: the same ids come back from the journal.
        let again = try Self.open(BarkbellStore.makeContainer(directory: folder), clock: gym.clock)
        XCTAssertEqual(ids(again.port), beforeRestart)
    }

    /// From no workout: the idle snapshot only starts today's workout; the start commits with its receipt.
    func testStartTodayFromIdle() throws {
        let gym = try Self.gym(start: false)
        let idle = gym.port.snapshot
        XCTAssertFalse(idle.running)
        XCTAssertNil(idle.summary)
        XCTAssertEqual(gym.port.today.mode, .today)
        XCTAssertEqual(gym.port.today.sessionID, idle.session)
        let device = UUID()
        let at = Self.noon.addingTimeInterval(5)
        let refused = gym.port.transact(
            command(gym, .log(weight: 0, amount: 1), row: 0, at: at, device: device, sequence: 1), now: at)
        XCTAssertEqual(refused.outcome, .rejected(.unavailable))
        let start = command(gym, .startToday, row: nil, at: at, device: device, sequence: 2)
        let replies = gym.bridge.receive(.command(start), now: at)
        guard case .receipt(let receipt) = replies.first, case .snapshot(let state) = replies.last else {
            return XCTFail("\(replies)")
        }
        XCTAssertEqual(receipt.outcome, .accepted)
        XCTAssertTrue(state.running)
        XCTAssertNotEqual(state.session, idle.session)
        XCTAssertGreaterThan(state.createdAt ?? .distantPast, idle.createdAt ?? .distantFuture)
        XCTAssertEqual(receipt.committedRevision, state.revision)
        XCTAssertNotNil(gym.store.active)
        XCTAssertEqual(gym.port.receipt(device: device, sequence: 2), receipt)
        XCTAssertEqual(gym.port.receipt(device: device, sequence: 1), refused)
        // Delivered again: the same receipt, no second workout.
        XCTAssertEqual(gym.port.transact(start, now: at.addingTimeInterval(9)), receipt)
        let count = try ModelContext(gym.db).fetchCount(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(count, 1)
        XCTAssertEqual(gym.port.today.mode, .live)
    }

    /// Display units in, kilograms stored: a pound user's loads are pounds; 135 lb is stored as 61.235 kg.
    func testUnitConversion() throws {
        let gym = try Self.gym(unit: "lb")
        let s = gym.port.snapshot
        let move = try XCTUnwrap(s.move), row = try XCTUnwrap(s.row)
        XCTAssertEqual(move.unit, .lb)
        XCTAssertTrue(move.loads.contains(row.weight))
        XCTAssertEqual(move.loads, move.loads.sorted())
        let entry = try XCTUnwrap(gym.store.active?.current)
        let stored = try XCTUnwrap(entry.rows.first { $0.completedAt == nil && !$0.isWarmup })
        XCTAssertEqual(row.weight, TrainingWatchPort.display(stored.kg, .lb))
        let heavier = try XCTUnwrap(move.loads.first { $0 > row.weight })
        let at = Self.noon.addingTimeInterval(60)
        let c = command(gym, .log(weight: heavier, amount: row.amount), row: row.id, at: at, device: UUID(), sequence: 1)
        XCTAssertEqual(gym.port.transact(c, now: at).outcome, .accepted)
        let logged = try XCTUnwrap(gym.store.active?.entries.flatMap(\.rows).first { $0.id == stored.id })
        XCTAssertEqual(logged.kg, heavier * 0.45359237, accuracy: 1e-9)
        XCTAssertEqual(gym.port.snapshot.moves.flatMap(\.rows).first { $0.id == row.id }?.weight, heavier)
        // A load the crown does not offer is refused, nothing stored.
        let odd = command(gym, .log(weight: heavier + 0.3, amount: 5), row: gym.port.snapshot.row?.id, at: at, device: UUID(), sequence: 1)
        XCTAssertEqual(gym.port.transact(odd, now: at).outcome, .rejected(.invalidValue))
    }

    /// The preview the wrist shows is the store's own `finishPreview()`: sets counted, cards in the pack, void.
    func testPreviewFiguresAgreeWithFinishPreview() throws {
        let gym = try Self.gym()
        let device = UUID()
        var t = Self.noon.addingTimeInterval(60)
        var sequence: UInt64 = 0
        // Four working sets, 30 s apart, then a preview ten minutes later (sets filled by time count too).
        for _ in 0..<4 {
            sequence += 1
            let row = try XCTUnwrap(gym.port.snapshot.row)
            let c = command(gym, .log(weight: row.weight, amount: row.amount), row: row.id, at: t, device: device, sequence: sequence)
            XCTAssertEqual(gym.port.transact(c, now: t).outcome, .accepted)
            t.addTimeInterval(30)
        }
        t.addTimeInterval(600)
        sequence += 1
        let preview = command(gym, .preview(.finish), row: nil, at: t, device: device, sequence: sequence)
        XCTAssertEqual(gym.port.transact(preview, now: t).outcome, .accepted)
        let expected = try gym.store.clock.pin(t) { try gym.store.finishPreview() }
        let shown = try XCTUnwrap(gym.port.snapshot.preview)
        XCTAssertEqual(shown.counted, expected.counted)
        XCTAssertEqual(shown.planned, expected.planned)
        XCTAssertEqual(shown.cards, expected.cards)
        XCTAssertEqual(shown.voidPack, expected.voidPack)
        XCTAssertGreaterThan(shown.counted, 4, "sets backed by time are counted")
        // Confirming it ends the workout with those figures.
        sequence += 1
        let confirm = command(gym, .finish(.finish, confirmed: true), row: nil, at: t, device: device, sequence: sequence)
        XCTAssertEqual(gym.port.finish(exit: .finish, confirmed: true, command: confirm, now: t).outcome, .accepted)
        let summary = try XCTUnwrap(gym.port.snapshot.summary)
        XCTAssertEqual(summary.logged + summary.byPlan, expected.counted)
        XCTAssertEqual(summary.cards, expected.cards)
    }

    // MARK: FIXLIST-001 items 6 and 7

    /// The watch ends the workout: its result is queued for the phone and handed out once — not while the phone is in
    /// the background or another sheet is up, never again after it was shown (also after a relaunch).
    func testWatchFinishQueuesTheResultOnce() throws {
        let gym = try Self.gym()
        let suite = "watch.results." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let clock = Clock(Self.noon)
        let results = WatchFinishedResults(defaults: defaults, now: { clock.date })
        let device = UUID()
        var t = Self.noon.addingTimeInterval(60)
        // A wrist log queues nothing.
        let first = gym.port.snapshot
        let row = try XCTUnwrap(first.row)
        let log = command(gym, .log(weight: row.weight, amount: row.amount), row: row.id, at: t, device: device, sequence: 1)
        XCTAssertEqual(gym.port.transact(log, now: t).outcome, .accepted)
        results.watchChanged(from: first, to: gym.port.snapshot)
        XCTAssertNil(results.pending)
        // The wrist ends the workout (preview, then the confirmed finish, as the watch does it).
        t.addTimeInterval(600)
        let preview = command(gym, .preview(.finish), row: nil, at: t, device: device, sequence: 2)
        XCTAssertEqual(gym.port.transact(preview, now: t).outcome, .accepted)
        let running = gym.port.snapshot
        let confirm = command(gym, .finish(.finish, confirmed: true), row: nil, at: t, device: device, sequence: 3)
        XCTAssertEqual(gym.port.finish(exit: .finish, confirmed: true, command: confirm, now: t).outcome, .accepted)
        let ended = gym.port.snapshot
        XCTAssertFalse(ended.running)
        XCTAssertNotNil(ended.summary)
        XCTAssertNil(gym.store.active)
        results.watchChanged(from: running, to: ended)
        let id = ended.session
        XCTAssertEqual(results.pending, id)
        // It is the finished workout the result screen opens.
        XCTAssertEqual(try gym.cards.settle(workoutID: id).workoutID, id)

        // Background, a sheet up, another page on the cover: it waits.
        XCTAssertNil(results.take(appActive: false, presenting: false, route: nil, liveWorkout: nil))
        XCTAssertNil(results.take(appActive: true, presenting: true, route: nil, liveWorkout: nil))
        XCTAssertNil(results.take(appActive: true, presenting: false, route: .detail("0025"), liveWorkout: nil))
        XCTAssertEqual(results.pending, id)
        // Active, nothing else up (the phone's logger of that very workout may still be open): once.
        XCTAssertEqual(results.take(appActive: true, presenting: false, route: .workout(id), liveWorkout: nil), id)
        XCTAssertNil(results.take(appActive: true, presenting: false, route: nil, liveWorkout: nil))
        XCTAssertNil(results.pending)
        // The same change seen again, and a relaunch: never again.
        results.watchChanged(from: running, to: ended)
        XCTAssertNil(results.pending)
        let relaunched = WatchFinishedResults(defaults: defaults, now: { clock.date })
        XCTAssertNil(relaunched.take(appActive: true, presenting: false, route: nil, liveWorkout: nil))
        XCTAssertEqual(relaunched.seen, [id])
        // A phone-side refresh of the ended workout (no summary change) queues nothing.
        relaunched.watchChanged(from: ended, to: ended)
        XCTAssertNil(relaunched.pending)

        // A result nobody came back for within 12 hours is dropped; so is one overtaken by a new live workout.
        let late = UUID()
        relaunched.queue(late)
        clock.date.addTimeInterval(12 * 3600 + 1)
        XCTAssertNil(relaunched.take(appActive: true, presenting: false, route: nil, liveWorkout: nil))
        XCTAssertNil(relaunched.pending)
        let overtaken = UUID()
        relaunched.queue(overtaken)
        XCTAssertNil(relaunched.take(appActive: true, presenting: false, route: nil, liveWorkout: UUID()))
        XCTAssertNil(relaunched.pending)
        XCTAssertFalse(relaunched.seen.contains(late))
    }

    /// A set logged on the wrist reaches the phone's coach as the logger's own event; while the phone is away it is
    /// state only: the director's state moves (the set's time is recorded) and nothing is shown or spoken.
    func testWristLogReachesTheCoachWithoutAMoment() throws {
        let gym = try Self.gym()
        let profile = try XCTUnwrap(ModelContext(gym.db).fetch(FetchDescriptor<UserProfile>()).first)
        let coach = CoachSession(clock: { gym.clock.date }, seed: 11, persist: false, automaticDismissal: false)
        coach.configure(profile)
        let session = gym.port.snapshot.session
        _ = coach.send(.workoutStarted(id: session.uuidString))
        coach.endPresentation()
        func lastSetAt() throws -> Bool {
            let state = try XCTUnwrap(coach.directorState)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
            return json["lastSetAt"] != nil
        }
        XCTAssertFalse(try lastSetAt())
        let device = UUID()
        var t = Self.noon.addingTimeInterval(60)
        gym.clock.date = t

        // Phone locked / in the background: one state-only set, exactly the logger's figures.
        let before = gym.port.snapshot
        let row = try XCTUnwrap(before.row)
        let log = command(gym, .log(weight: row.weight, amount: row.amount), row: row.id, at: t, device: device, sequence: 1)
        XCTAssertEqual(gym.port.transact(log, now: t).outcome, .accepted)
        let after = gym.port.snapshot
        let events = WristCoach.events(from: before, to: after, store: gym.store, foreground: false)
        XCTAssertEqual(events.count, 1)
        guard case .setLogged(let set) = events.first else { return XCTFail("not a logged set: \(events)") }
        let live = try XCTUnwrap(gym.store.active)
        let logged = try XCTUnwrap(live.entries.flatMap(\.rows).first { $0.id == live.undoableSetID })
        XCTAssertTrue(set.stateOnly)
        XCTAssertEqual(set.kg, logged.kg, accuracy: 1e-9)
        XCTAssertEqual(set.reps, logged.reps)
        XCTAssertEqual(set.plannedSets, live.entries.flatMap(\.rows).filter { !$0.isWarmup }.count)
        XCTAssertGreaterThan(set.plannedSets ?? 0, 1)
        XCTAssertEqual(set.completedSets, 1)
        let voices = try XCTUnwrap(coach.directorState).voiceCount
        // VOICE-003: START's opener stays on screen while its clip plays (a started line always finishes); the wrist
        // set changes nothing on screen.
        let onScreen = coach.current?.line.id
        XCTAssertNil(coach.send(events))
        XCTAssertEqual(coach.current?.line.id, onScreen)
        XCTAssertNil(coach.directorState?.activePriority)
        XCTAssertEqual(coach.directorState?.voiceCount, voices)
        XCTAssertTrue(try lastSetAt(), "the coach heard the set")
        // The rest notice's identity (FIXLIST-001 item 8): the generation the watch sees, for exactly this deadline.
        let deadline = try XCTUnwrap(after.restEnd)
        XCTAssertEqual(gym.store.restGeneration(workoutID: session, deadline: deadline), after.restGeneration)
        XCTAssertNil(gym.store.restGeneration(workoutID: session, deadline: deadline.addingTimeInterval(5)))
        XCTAssertNil(gym.store.restGeneration(workoutID: UUID(), deadline: deadline))

        // The phone in front: the same set is the logger's ordinary event (it may speak).
        t.addTimeInterval(100)
        gym.clock.date = t
        let again = gym.port.snapshot
        let next = try XCTUnwrap(again.row)
        let second = command(gym, .log(weight: next.weight, amount: next.amount), row: next.id, at: t, device: device, sequence: 2)
        XCTAssertEqual(gym.port.transact(second, now: t).outcome, .accepted)
        let shown = WristCoach.events(from: again, to: gym.port.snapshot, store: gym.store, foreground: true)
        guard case .setLogged(let loud) = shown.first, shown.count == 1 else { return XCTFail("\(shown)") }
        XCTAssertFalse(loud.stateOnly)
        XCTAssertEqual(loud.completedSets, 2)

        // An undo from the wrist (while its rest runs) logs nothing: no event.
        let beforeUndo = gym.port.snapshot
        let undo = command(gym, .undo, row: beforeUndo.lastLoggedRow, at: t, device: device, sequence: 3)
        XCTAssertEqual(gym.port.transact(undo, now: t).outcome, .accepted)
        XCTAssertEqual(WristCoach.events(from: beforeUndo, to: gym.port.snapshot, store: gym.store, foreground: false).count, 0)

        // A wrist miss while away: a state-only failure (RPE 10, no reps), silent.
        t.addTimeInterval(100)
        gym.clock.date = t
        let beforeMiss = gym.port.snapshot
        let missRow = try XCTUnwrap(beforeMiss.row)
        let miss = command(gym, .miss, row: missRow.id, at: t, device: device, sequence: 4)
        XCTAssertEqual(gym.port.transact(miss, now: t).outcome, .accepted)
        let missed = WristCoach.events(from: beforeMiss, to: gym.port.snapshot, store: gym.store, foreground: false)
        guard case .setLogged(let failure) = missed.first, missed.count == 1 else { return XCTFail("\(missed)") }
        XCTAssertTrue(failure.stateOnly)
        XCTAssertEqual(failure.rpe, 10)
        XCTAssertEqual(failure.reps, 0)
        let shownBeforeMiss = coach.current?.line.id
        XCTAssertNil(coach.send(missed))
        XCTAssertEqual(coach.current?.line.id, shownBeforeMiss, "nothing new on screen")
    }

    /// The revision only rises: across phone edits, a restart and further edits; live measurements never move it.
    func testRevisionMonotonicAcrossRestartAndUntouchedByVitals() throws {
        let folder = try temporaryStore()
        let gym = try Self.gym(directory: folder)
        var seen = [gym.port.snapshot.revision]
        let at = Self.noon.addingTimeInterval(60)
        _ = try logFirst(gym, device: UUID(), sequence: 1, at: at)
        seen.append(gym.port.snapshot.revision)
        let session = gym.port.snapshot.session
        for bpm in [118.0, 121, 125] {
            _ = gym.bridge.receive(.vitals(session: session, bpm: bpm, kcal: bpm / 3), now: at)
            XCTAssertEqual(gym.port.snapshot.revision, seen.last)
            XCTAssertEqual(gym.port.snapshot.heartRate, bpm)
        }
        try gym.store.endRest()
        seen.append(gym.port.snapshot.revision)
        let again = try Self.open(BarkbellStore.makeContainer(directory: folder), clock: gym.clock)
        XCTAssertEqual(again.port.snapshot.revision, seen.last)
        let entry = try XCTUnwrap(again.store.active?.current)
        try again.store.addSet(entryID: entry.id)
        seen.append(again.port.snapshot.revision)
        XCTAssertEqual(seen, seen.sorted())
        XCTAssertEqual(Set(seen).count, seen.count, "every change moved it: \(seen)")
        // A refresh that changes nothing leaves it alone.
        try again.store.refresh()
        XCTAssertEqual(again.port.snapshot.revision, seen.last)
    }

    /// An offline batch arrives minutes later: each set keeps its tap time (so their spacing), the rest is anchored to
    /// the last one; a tap stamped in the future or before the start is clamped. The phone's own calls keep "now".
    func testTapTimeClampingWithOfflineBatch() throws {
        let gym = try Self.gym()
        let device = UUID()
        let start = gym.port.snapshot.started
        let base = start.addingTimeInterval(120)
        var commands: [Command] = []
        var rows: [Int] = []
        var probe = gym.port.snapshot
        for (i, offset) in [0.0, 95, 230].enumerated() {
            let row = try XCTUnwrap(probe.row)
            rows.append(row.id)
            commands.append(
                Command(
                    device: device, sequence: UInt64(i + 1), session: probe.session, revision: probe.revision,
                    row: row.id, action: .log(weight: row.weight, amount: row.amount), at: base.addingTimeInterval(offset)))
            // The wrist's own optimistic view moves on to the next row.
            if let e = probe.moves.firstIndex(where: { $0.rows.contains { $0.id == row.id } }),
                let r = probe.moves[e].rows.firstIndex(where: { $0.id == row.id })
            {
                probe.moves[e].rows[r].status = .logged
            }
        }
        let delivered = base.addingTimeInterval(1_200)
        let replies = gym.bridge.receive(.commands(commands), now: delivered)
        guard case .settled(let receipts, let state) = replies.first else { return XCTFail("\(replies)") }
        XCTAssertEqual(receipts.map(\.outcome), [.accepted, .accepted, .accepted])
        let times = rows.compactMap { id in state.moves.flatMap(\.rows).first { $0.id == id }?.loggedAt }
        XCTAssertEqual(times, [0.0, 95, 230].map { base.addingTimeInterval($0) })
        XCTAssertEqual(state.restEnd, base.addingTimeInterval(230 + Double(state.restLength)))
        // Clamped: a tap after the receive time, a tap before the start.
        let next = try XCTUnwrap(state.row)
        let future = Command(
            device: device, sequence: 4, session: state.session, revision: state.revision, row: next.id,
            action: .log(weight: next.weight, amount: next.amount), at: delivered.addingTimeInterval(500))
        XCTAssertEqual(gym.port.transact(future, now: delivered).outcome, .accepted)
        XCTAssertEqual(gym.port.snapshot.moves.flatMap(\.rows).first { $0.id == next.id }?.loggedAt, delivered)
        // The store's own variant clamps the same way; the phone's call without `at` uses its clock.
        let entry = try XCTUnwrap(gym.store.active?.entries.first { $0.rows.contains { $0.completedAt == nil && !$0.isWarmup } })
        let open = try XCTUnwrap(entry.rows.first { $0.completedAt == nil && !$0.isWarmup })
        gym.clock.date = delivered.addingTimeInterval(10)
        try gym.store.logSet(open.id, kg: open.kg, reps: open.reps, at: start.addingTimeInterval(-600))
        XCTAssertEqual(gym.store.active?.entries.flatMap(\.rows).first { $0.id == open.id }?.completedAt, start)
        let other = try XCTUnwrap(gym.store.active?.entries.flatMap(\.rows).first { $0.completedAt == nil && !$0.isWarmup })
        try gym.store.logSet(other.id, kg: other.kg, reps: other.reps)
        XCTAssertEqual(gym.store.active?.entries.flatMap(\.rows).first { $0.id == other.id }?.completedAt, gym.clock.date)
    }

    /// The watch's saved Health workout, reported before the finish is settled, owns the session and its average
    /// lands in the summary once there is one.
    func testWatchSaveBeforeFinishKeepsAverage() throws {
        let gym = try Self.gym()
        let session = gym.port.snapshot.session
        let workout = UUID()
        let at = Self.noon.addingTimeInterval(60)
        let before = gym.port.snapshot
        XCTAssertEqual(gym.bridge.receive(.saved(session: session, workout: workout, average: 133), now: at),
            [.savedAck(session: session, workout: workout)])
        XCTAssertEqual(gym.port.snapshot, before)
        XCTAssertEqual(gym.port.healthRecordOwner(for: session), .watch)
        let finish = command(gym, .finish(.unwell, confirmed: false), row: nil, at: at, device: UUID(), sequence: 1)
        XCTAssertEqual(gym.port.transact(finish, now: at).outcome, .rejected(.needsPreview))
        try gym.store.clock.pin(at) { _ = try gym.store.finish(.unwell) }
        XCTAssertEqual(gym.port.snapshot.summary?.averageHeartRate, 133)
        XCTAssertEqual(gym.port.snapshot.summary?.exit, .unwell)
    }
}

/// WATCH-002 part 3: one Health workout per session.
@MainActor final class WatchHealthOwnershipTests: XCTestCase {
    final class Owner: WorkoutHealthOwnership {
        var answer: WorkoutHealthOwner
        var asked = 0
        var after: (Int, WorkoutHealthOwner)?
        init(_ answer: WorkoutHealthOwner) { self.answer = answer }
        func healthOwner(for session: UUID) -> WorkoutHealthOwner {
            asked += 1
            if let (count, next) = after, asked >= count { answer = next }
            return answer
        }
    }

    func testWatchOwnedWorkoutIsOnlyReconciled() async throws {
        let g = try HealthWriterTests.Gym()
        let workout = UUID()
        let owner = Owner(.watch(workout: workout, average: 128.4))
        g.writer.watchOwnership = owner
        let message = await g.writer.write(g.session.id)
        XCTAssertEqual(g.fake.attempts, 0, message)
        XCTAssertEqual(try g.records("workoutWrite").first?.sampleID, workout)
        XCTAssertEqual(try g.records("avgHeartRate").first?.value, 128)
        _ = await g.writer.write(g.session.id)
        XCTAssertEqual(g.fake.attempts, 0)
        XCTAssertEqual(try g.records("workoutWrite").count, 1)
    }

    func testFallbackWaitsForAnOutstandingWatchSave() async throws {
        let g = try HealthWriterTests.Gym()
        let workout = UUID()
        let owner = Owner(.awaitingWatch)
        owner.after = (3, .watch(workout: workout, average: nil))
        g.writer.watchOwnership = owner
        g.writer.watchPoll = .milliseconds(10)
        _ = await g.writer.write(g.session.id)
        XCTAssertEqual(g.fake.attempts, 0, "the phone waited and the watch's save arrived")
        XCTAssertEqual(try g.records("workoutWrite").first?.sampleID, workout)
    }

    func testFallbackWritesWhenTheWatchNeverSaves() async throws {
        let g = try HealthWriterTests.Gym()
        let owner = Owner(.awaitingWatch)
        g.writer.watchOwnership = owner
        g.writer.watchPoll = .milliseconds(10)
        g.writer.watchGrace = .milliseconds(60)
        _ = await g.writer.write(g.session.id)
        XCTAssertEqual(g.fake.attempts, 1)
        XCTAssertGreaterThan(owner.asked, 1)
    }

    func testImportedWorkoutIsNeverWritten() async throws {
        let g = try HealthWriterTests.Gym()
        g.session.outcome = importedWorkoutOutcome
        try g.db.mainContext.save()
        _ = await g.writer.write(g.session.id)
        XCTAssertEqual(g.fake.attempts, 0)
    }
}
