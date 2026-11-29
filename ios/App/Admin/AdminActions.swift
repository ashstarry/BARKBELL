// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import UIKit
import WidgetKit

/// TASK-019: everything the admin panel does, as plain functions over the app's own stores. Each returns the one line
/// the panel shows. They change data through the same store entry points the app uses (`TrainingStore`, `CardStore`,
/// `HistoryImportService`, `DataWipe`, `LowSleepDay`); the few that cannot be reached by playing are marked
/// "cheat" in the panel (the clock, grants, points, the month reward, forced states).
@MainActor struct AdminActions {
    let container: ModelContainer
    let cards: CardStore
    let training: TrainingStore
    /// The shell's rest clock (nil in tests); a workout action keeps it on the store's deadline, as the logger does.
    var rest: RestSession?
    /// Post what a real day change posts after a clock jump (off in tests that check it separately).
    var announceDayChange = true

    enum Failure: Error, CustomStringConvertible {
        case noWorkout, noProfile, nothingOpen, unknownCard
        var description: String {
            switch self {
            case .noWorkout: "No workout is running."
            case .noProfile: "No gym yet: finish setup or load the demo gym first."
            case .nothingOpen: "Nothing left to log in this exercise."
            case .unknownCard: "No such card."
            }
        }
    }

    // MARK: 1 Clock (cheat)

    /// Move the app's clock by `seconds`. A running rest keeps its real end (the store's deadline moves with the
    /// clock); then the app runs what a real day change runs.
    @discardableResult func jump(by seconds: TimeInterval) -> String {
        AppClock.offset += seconds
        keepRestOnRealTime(after: seconds)
        dayChanged()
        return "Clock " + Self.describe(AppClock.offset) + "."
    }

    /// Set the app's clock to `date`.
    @discardableResult func set(to date: Date) -> String {
        let delta = date.timeIntervalSince(AppClock.now())
        return jump(by: delta)
    }

    /// Back to real time.
    @discardableResult func realTime() -> String {
        let delta = -AppClock.offset
        AppClock.offset = 0
        keepRestOnRealTime(after: delta)
        dayChanged()
        return "Clock back to real time."
    }

    private func keepRestOnRealTime(after delta: TimeInterval) {
        guard delta != 0, training.active?.restDeadline != nil else { return }
        try? training.adjustRest(seconds: Int(delta.rounded()))
    }

    /// What the system tells the app when the day changes or the app comes back: the store recomputes the day
    /// (streak, shield, missed-day shift, month reward), reminders and widgets replan, the watch link republishes.
    func dayChanged() {
        try? training.refreshDay()
        try? cards.refresh()
        guard announceDayChange else { return }
        let centre = NotificationCenter.default
        centre.post(name: .NSCalendarDayChanged, object: nil)
        centre.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        centre.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        WidgetCenter.shared.reloadAllTimelines()
        AdminWatchMirror.send(offset: AppClock.offset)
    }

    /// "+2 d 3 h" for an offset; "real time" for none.
    nonisolated static func describe(_ offset: TimeInterval) -> String {
        guard offset.magnitude >= 1 else { return "real time" }
        let sign = offset < 0 ? "−" : "+"
        var left = Int(offset.magnitude.rounded())
        let days = left / 86_400; left %= 86_400
        let hours = left / 3600; left %= 3600
        let minutes = left / 60
        var parts: [String] = []
        if days > 0 { parts.append("\(days) d") }
        if hours > 0 { parts.append("\(hours) h") }
        if minutes > 0 || parts.isEmpty { parts.append("\(minutes) min") }
        return sign + parts.joined(separator: " ")
    }

    // MARK: 2 Workout

    /// Start today's workout (the home screen's start key).
    func startToday() throws -> UUID {
        guard try profile() != nil else { throw Failure.noProfile }
        if let id = training.active?.id { return id }
        return try training.startToday()
    }

    /// Log the next open set of the current exercise as prescribed.
    @discardableResult func logNextSet() throws -> String {
        guard let session = training.active else { throw Failure.noWorkout }
        guard let entry = session.current, let row = Self.openRows(entry).first else { throw Failure.nothingOpen }
        try log(row, in: entry, kg: nil)
        let name = training.displayName(exerciseID: entry.exerciseID, language: .english)
        return "Logged \(Self.weight(row.kg > 0 ? row.kg : entry.targetKg)) × \(row.reps > 0 ? row.reps : entry.targetReps) on \(name)."
    }

    /// Log every open set of the current exercise as prescribed.
    @discardableResult func logExercise() throws -> String {
        guard let session = training.active else { throw Failure.noWorkout }
        guard let entry = session.current else { throw Failure.nothingOpen }
        let rows = Self.openRows(entry)
        guard !rows.isEmpty else { throw Failure.nothingOpen }
        for row in rows { try log(row, in: entry, kg: nil) }
        return "Logged \(rows.count) sets of \(training.displayName(exerciseID: entry.exerciseID, language: .english))."
    }

    /// How a workout ends from the panel.
    enum Finish: String, CaseIterable { case complete, record, abandoned, unwell }

    /// End the running workout. `complete` logs every open set first; `record` logs one set heavier than ever, then
    /// completes; `abandoned` ends it as it stands (under 60 % the training pack is lost); `unwell` is the unwell exit.
    func finish(_ how: Finish) throws -> (UUID, String) {
        guard let session = training.active else { throw Failure.noWorkout }
        switch how {
        case .complete:
            try logEverything()
            return (try training.finish(.completed), "Finished complete.")
        case .record:
            // A record needs an earlier best of the same lift (the store compares with history), so the heavier set
            // goes on a lift that has one.
            let open = (training.active?.entries ?? []).filter { !$0.timed && Self.openRows($0).contains { !$0.isWarmup } }
            let entry = open.first { $0.previousKg != nil } ?? open.first
            if let entry, let row = Self.openRows(entry).first(where: { !$0.isWarmup }) {
                let best = max(entry.previousKg ?? 0, entry.targetKg, entry.rows.map(\.kg).max() ?? 0)
                try log(row, in: entry, kg: best + 10)
            }
            try logEverything()
            let id = try training.finish(.completed)
            return (id, entry?.previousKg == nil
                ? "Finished; no lift today has an earlier best, so no record (train these lifts once first)."
                : "Finished with a personal record.")
        case .abandoned:
            let progress = session.progress
            let id = try training.finish(.abandoned)
            return (id, progress < 0.6 ? "Abandoned at \(Int(progress * 100)) % (under 60 %)."
                : "Abandoned at \(Int(progress * 100)) % — already past 60 %, the pack is kept.")
        case .unwell:
            return (try training.finish(.unwell), "Finished as unwell.")
        }
    }

    /// The rest ends in five seconds.
    @discardableResult func restEndsSoon() throws -> String {
        guard let deadline = training.active?.restDeadline else { throw Failure.noWorkout }
        let change = 5 - deadline.timeIntervalSince(AppClock.now())
        try training.adjustRest(seconds: Int(change.rounded()))
        syncRest()
        return "Rest ends in 5 s."
    }

    /// The rest ends now, so the over-run starts counting.
    @discardableResult func restOverrun() throws -> String {
        guard let deadline = training.active?.restDeadline else { throw Failure.noWorkout }
        try training.adjustRest(seconds: -Int(deadline.timeIntervalSince(AppClock.now()).rounded(.up)) - 1)
        syncRest()
        return "Rest is over; the over-run counts from now."
    }

    private func logEverything() throws {
        for entry in training.active?.entries ?? [] {
            for row in Self.openRows(entry) { try log(row, in: entry, kg: nil) }
        }
    }

    private func log(_ row: TrainingSetView, in entry: TrainingEntryView, kg: Double?) throws {
        let weight = kg ?? (row.kg > 0 ? row.kg : entry.targetKg)
        let reps = row.reps > 0 ? row.reps : max(1, entry.targetReps)
        _ = try training.logSet(row.id, kg: weight, reps: reps, confirmTypo: true)
        syncRest()
    }

    /// What the logger does after a log: the rest clock follows the store's deadline (on the real clock).
    private func syncRest() {
        guard let rest, let session = training.active else { return }
        rest.restore(workoutID: session.id, deadline: session.restDeadline.map(AppClock.real))
    }

    static func openRows(_ entry: TrainingEntryView) -> [TrainingSetView] {
        entry.rows.filter { $0.completedAt == nil && !$0.isFailed }
    }

    static func weight(_ kg: Double) -> String { kg.rounded() == kg ? "\(Int(kg)) kg" : String(format: "%.1f kg", kg) }

    // MARK: 3 History

    /// Replace the gym with the four-week demo gym, ending today (on the app's clock).
    @discardableResult func loadDemoGym() throws -> String {
        let demo = try BarkbellStore.makeContainer(inMemory: true)
        try DemoSeed.populate(in: demo, endingAt: AppClock.now())
        try BarkbellBackup.restore(BarkbellBackup.export(from: demo), into: container)
        try refreshAll()
        return "Demo gym loaded: four weeks of training ending today."
    }

    /// Train on each of the last `days` days (cheat: the clock travels back, a real workout is logged and finished
    /// through the store each day, the clock comes back).
    @discardableResult func addTrainingDays(_ days: Int) throws -> String {
        guard try profile() != nil else { throw Failure.noProfile }
        guard training.active == nil else { return "Finish the running workout first." }
        let start = AppClock.offset
        defer { AppClock.offset = start; try? training.refreshDay() }
        var done = 0
        for back in stride(from: days, through: 1, by: -1) {
            AppClock.offset = start - Double(back) * 86_400
            try training.refreshDay()
            guard (try? training.startToday()) != nil else { continue }
            try logEverything()
            _ = try training.finish(.completed)
            done += 1
        }
        return "Trained on \(done) of the last \(days) days."
    }

    /// A missed day: the clock moves on a day without training (cheat).
    @discardableResult func missDay() -> String {
        jump(by: 86_400)
        return "Skipped a day: the clock is now " + Self.describe(AppClock.offset) + "."
    }

    /// A made-up day: a short session yesterday (cheat: the clock travels back for it).
    @discardableResult func madeUpDay() throws -> String {
        guard try profile() != nil else { throw Failure.noProfile }
        guard training.active == nil else { return "Finish the running workout first." }
        let start = AppClock.offset
        defer { AppClock.offset = start; try? training.refreshDay() }
        AppClock.offset = start - 86_400
        _ = try training.startQuick(minutes: 20)
        try logEverything()
        _ = try training.finish(.completed)
        return "Trained yesterday (a 20-minute session)."
    }

    /// Import the bundled sample Hevy CSV through the app's importer.
    @discardableResult func importSample(bundle: Bundle = .main) throws -> String {
        guard let url = bundle.url(forResource: "import_sample_hevy", withExtension: "csv") else {
            return "No sample CSV in this build."
        }
        let service = HistoryImportService(container: container, catalogue: training.catalogue, lowSleep: training.lowSleep)
        let preview = try service.preview(fileAt: url)
        let batch = try service.confirm(preview)
        NotificationCenter.default.post(name: .historyImportChanged, object: nil)
        try refreshAll()
        return batch == nil ? "The sample had nothing new to import." : "Imported the sample CSV."
    }

    /// Delete everything (Settings → Delete my data).
    func wipe() async throws -> String {
        rest?.finish()
        try await DataWipe.live(container: container).run()
        training.lowSleep.reset()
        try refreshAll()
        return "Everything deleted; onboarding is next."
    }

    // MARK: 4 Cards (cheat)

    /// One sealed pack of `type`, waiting in Cards.
    @discardableResult func grantPack(_ type: PackType) throws -> String {
        try cards.transaction { tx in
            guard tx.profile != nil else { throw Failure.noProfile }
            let sealed = tx.opener.seal(Pack(type), using: &tx.journal.rng)
            _ = try tx.enqueue(sealed, pack: Pack(type), reason: PackReason.extra.rawValue, workoutID: nil,
                               date: cards.now(), index: tx.packs.count)
        }
        return "A \(type.rawValue) pack is waiting in Cards."
    }

    /// Card `number` (1…60) at `stars` (1…3) in the binder.
    @discardableResult func giveCard(_ number: Int, stars: Int) throws -> String {
        guard cards.catalog[CardInventoryTransaction.cardID(number)] != nil, (1...3).contains(stars) else {
            throw Failure.unknownCard
        }
        let target = [StarThresholds.standard.one, StarThresholds.standard.two, StarThresholds.standard.three][stars - 1]
        try cards.transaction { tx in
            guard tx.profile != nil else { throw Failure.noProfile }
            let rows = try tx.context.fetch(FetchDescriptor<CardOwnership>()).filter { $0.cardNumber == number }
            let row = rows.first ?? CardOwnership()
            if rows.isEmpty { row.cardNumber = number; tx.context.insert(row) }
            row.copies = target
            for extra in rows.dropFirst() { tx.context.delete(extra) }
        }
        try cards.refresh()
        return "Card #\(String(format: "%03d", number)) is now \(String(repeating: "★", count: stars))."
    }

    /// A pack with exactly the copies of card `number` that lift it to its next star.
    @discardableResult func grantStarUp(_ number: Int) throws -> String {
        let id = CardInventoryTransaction.cardID(number)
        guard cards.catalog[id] != nil else { throw Failure.unknownCard }
        guard let needed = cards.collection.progress(id).copiesToNextStar else { return "Card #\(id) is already ★★★." }
        let count = min(3, max(1, needed))
        try cards.transaction { tx in
            guard tx.profile != nil else { throw Failure.noProfile }
            let pack = Pack(.standard, related: [], cardCount: count)
            _ = try tx.enqueue(Array(repeating: CardCopy(id: id), count: count), pack: pack,
                               reason: PackReason.extra.rawValue, workoutID: nil, date: cards.now(), index: tx.packs.count)
        }
        return "A pack with \(count) × #\(id) is waiting" + (needed > 3 ? " (one more pack needed)." : " — open it for the star-up.")
    }

    /// This week's points set to just past `tier`'s threshold (the rank packs come with the next workout's result).
    @discardableResult func reachRank(_ tier: WeeklyTier) throws -> String {
        let points = tier.threshold + 1
        let now = cards.now(), calendar = cards.calendar
        try cards.transaction { tx in
            guard tx.profile != nil else { throw Failure.noProfile }
            tx.journal.ledger = try Self.ledger(tx.journal.ledger, settingWeekOf: now, to: points, calendar: calendar)
            let day = calendar.startOfDay(for: now)
            let monday = calendar.date(byAdding: .day, value: -((calendar.component(.weekday, from: day) + 5) % 7), to: day)!
            let week = try tx.context.fetch(FetchDescriptor<WeeklyScore>()).first { calendar.isDate($0.weekStart, inSameDayAs: monday) }
            let row = week ?? WeeklyScore()
            if week == nil { row.weekStart = monday; tx.context.insert(row) }
            row.points = Int(points)
        }
        return "This week: \(Int(points)) points (\(String(describing: tier).capitalized))."
    }

    /// The ledger with the week containing `date` at `points` (the ledger keeps its weeks private: edited through
    /// its own coding, keyed exactly as `RewardLedger` keys them — the civil Monday at UTC midnight).
    static func ledger(_ ledger: RewardLedger, settingWeekOf date: Date, to points: Double, calendar: Calendar) throws -> RewardLedger {
        let day = calendar.startOfDay(for: date)
        let monday = calendar.date(byAdding: .day, value: -((calendar.component(.weekday, from: day) + 5) % 7), to: day)!
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let key = utc.date(from: calendar.dateComponents([.year, .month, .day], from: monday))!.timeIntervalSinceReferenceDate
        guard var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ledger)) as? [String: Any] else {
            return ledger
        }
        var scores = object["scores"] as? [Any] ?? []
        var found = false
        for index in stride(from: 0, to: scores.count - 1, by: 2) {
            if let stamp = scores[index] as? Double, abs(stamp - key) < 0.5 { scores[index + 1] = points; found = true }
        }
        if !found { scores += [key, points] }
        object["scores"] = scores
        return try JSONDecoder().decode(RewardLedger.self, from: JSONSerialization.data(withJSONObject: object))
    }

    /// The perfect-month gold pack of this month (once per month, as the real reward).
    @discardableResult func payMonthReward() throws -> String {
        let now = cards.now()
        let paid: Bool = try cards.transaction { tx in
            guard tx.profile != nil else { throw Failure.noProfile }
            guard let gold = tx.journal.ledger.claimAttendance(month: now, calendar: CardStore.gregorian(cards.calendar))
            else { return false }
            let sealed = tx.opener.seal(gold.pack, using: &tx.journal.rng)
            _ = try tx.enqueue(sealed, pack: gold.pack, reason: gold.reason.rawValue, workoutID: nil, date: now,
                               index: tx.packs.count)
            return true
        }
        return paid ? "This month's perfect-attendance gold pack is waiting." : "This month's reward was already paid."
    }

    /// TASK-036: today's paying workouts back to zero (the ledger keeps its days private: edited through its own
    /// coding, keyed as `RewardLedger` keys them — the civil date at UTC midnight).
    @discardableResult func resetPackQuota() throws -> String {
        let now = cards.now(), calendar = cards.calendar
        var cleared = 0
        try cards.transaction { tx in
            guard tx.profile != nil else { throw Failure.noProfile }
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            let key = utc.date(from: calendar.dateComponents([.year, .month, .day], from: now))!.timeIntervalSinceReferenceDate
            guard var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(tx.journal.ledger)) as? [String: Any]
            else { return }
            let sessions = object["sessions"] as? [Any] ?? []
            var kept: [Any] = []
            for index in stride(from: 0, to: sessions.count - 1, by: 2) {
                if let stamp = sessions[index] as? Double, abs(stamp - key) < 0.5 {
                    cleared = (sessions[index + 1] as? Int) ?? 0
                } else {
                    kept += [sessions[index], sessions[index + 1]]
                }
            }
            object["sessions"] = kept
            tx.journal.ledger = try JSONDecoder().decode(RewardLedger.self, from: JSONSerialization.data(withJSONObject: object))
        }
        return "Today's pack quota reset (\(cleared) paying workout\(cleared == 1 ? "" : "s") forgotten): two more may pay."
    }

    /// An empty binder: no cards, no packs, empty deck (the weekly points stay).
    @discardableResult func resetCollection() throws -> String {
        try cards.transaction { tx in
            guard !(try tx.isLocked()) else { throw CardStoreError.deckLocked }
            for row in try tx.context.fetch(FetchDescriptor<CardOwnership>()) { tx.context.delete(row) }
            for row in try tx.context.fetch(FetchDescriptor<CardPack>()) { tx.context.delete(row) }
            for row in try tx.context.fetch(FetchDescriptor<CardPackReceipt>()) { tx.context.delete(row) }
            tx.packs = []
            tx.receipts = [:]
            tx.collection = try CardCollection(holdings: [:], wishID: nil, misses: 0, starterGranted: false,
                                               catalog: cards.catalog)
            try tx.replaceSlots([nil, nil, nil])
            tx.journal.starterIDs = []
            tx.journal.starterDeck = []
            tx.journal.presets = [:]
        }
        try cards.refresh()
        return "Collection reset: no cards, no packs."
    }

    // MARK: 5 Coach

    /// Switch coach and tier at once (as Settings does).
    @discardableResult func setCoach(_ coachID: String, tier: String, coach session: CoachSession?) throws -> String {
        let context = ModelContext(container)
        guard let profile = try context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.id)])).first else {
            throw Failure.noProfile
        }
        profile.coachID = coachID
        profile.tier = tier
        try context.save()
        session?.configure(profile)
        try refreshAll()
        return "Coach \(coachID.capitalized), \(tier)."
    }

    // MARK: 6 Health and sleep

    /// Last night as the sleep check would judge it (cheat: forced reading).
    @discardableResult func forceSleep(_ decision: SleepDecision) throws -> String {
        training.lowSleep.force(decision)
        try training.refresh()
        NotificationCenter.default.post(name: .sleepChoiceChanged, object: nil)
        return switch decision {
        case .low(let minutes): "Last night: short (\(minutes) min)."
        case .ok(let minutes): "Last night: fine (\(minutes) min)."
        case .noData: "Last night: no data."
        }
    }

    /// A body-weight entry on each of the last 14 days (gently falling), through the store.
    @discardableResult func bodyWeightSeries(from kg: Double = 82, days: Int = 14) throws -> String {
        guard try profile() != nil else { throw Failure.noProfile }
        let now = AppClock.now()
        for back in stride(from: days - 1, through: 0, by: -1) {
            let date = now.addingTimeInterval(-Double(back) * 86_400)
            let value = kg - Double(days - 1 - back) * 0.15 + (back.isMultiple(of: 3) ? 0.3 : 0)
            try training.logBodyWeight((value * 10).rounded() / 10, at: date)
        }
        return "Logged \(days) body-weight entries."
    }

    // MARK: helpers

    func profile() throws -> UserProfile? {
        try ModelContext(container).fetch(FetchDescriptor<UserProfile>()).first
    }

    func refreshAll() throws {
        try cards.refresh()
        try training.refresh()
        try? training.refreshDay()
    }
}

/// TASK-019: the phone half of the watch's "phone clock" row: the offset rides along in the application context the
/// watch link already sends (one extra key the watch ignores; the admin watch list reads it).
enum AdminWatchMirror {
    static let key = "admin.clockOffset"
    @MainActor static func send(offset: TimeInterval) {
        #if BARKBELL_ADMIN
        AdminWatchMirrorSession.merge(key: key, value: offset)
        #endif
    }
}
#endif
