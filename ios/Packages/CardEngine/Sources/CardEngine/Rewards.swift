// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Historical values are for the package's simulator; the app always uses v2.
package enum WeeklyRankLadder: String, Sendable {
    case v1, v2

    func threshold(_ tier: WeeklyTier) -> Double {
        switch self {
        case .v1: return [0,30_000,100_000,350_000,1_200_000,5_000_000][tier.rawValue]
        case .v2: return [0,60_000,300_000,750_000,1_500_000,5_000_000][tier.rawValue]
        }
    }

    package func current(points: Double) -> WeeklyTier {
        WeeklyTier.allCases.last { points >= threshold($0) } ?? .bronze
    }
}

/// Monday-based local week ranks.
public enum WeeklyTier: Int, CaseIterable, Codable, Sendable {
    case bronze, silver, gold, platinum, diamond, legend
    public var threshold: Double { WeeklyRankLadder.v2.threshold(self) }

    /// Rank at a weekly cumulative score.
    public static func current(points: Double) -> Self {
        WeeklyRankLadder.v2.current(points:points)
    }

    /// Fraction through the current band. Legend is already complete.
    public static func progress(points: Double) -> Double {
        let tier = current(points: points)
        guard let next = Self(rawValue: tier.rawValue + 1) else { return 1 }
        return max(0, (points - tier.threshold) / (next.threshold - tier.threshold))
    }
}

/// A workout's termination path. Automatically closed workouts use their actual progress.
public enum WorkoutExit: Sendable { case finished, abandoned, automatic }

/// Provenance for result-screen reward badges.
public enum PackReason: String, Codable, Sendable {
    case quarter, sixtyPercent, complete, record, extra, tier, attendance, workout
}

/// A reward with its reason, ready to enqueue for opening.
public struct EarnedPack: Codable, Sendable {
    public let pack: Pack
    public let reason: PackReason
}

private struct PackBank: Codable, Sendable {
    var fraction = 0.0, record = false, extra = false, upgrade = false
    /// Highest progress ever shown for this workout. Undo lowers `fraction` but never this. Older saves omit it.
    var shown: Double?
    var shownFraction: Double { max(shown ?? 0, fraction) }
    func reasons(for schedule: WorkoutPackSchedule?) -> [PackReason] {
        let progress = schedule?.earned(at:fraction) ?? (PackProgress.cards(at:fraction) > 0 ? [.workout] : [])
        return progress + (record ? [.record] : []) + (extra ? [.extra] : [])
    }
}

/// Progress before settlement. Award each reached milestone once per workout.
public struct PackProgress: Sendable {
    public let fraction: Double, locked: Bool
    /// Earned pack reasons. Under the current rules there is at most one workout reason.
    public let milestones: [PackReason]
    /// Working slots illuminated at the three progress thresholds, from zero to three.
    public let cardsGained: Int
    static func cards(at fraction: Double) -> Int { WorkoutPackSchedule.standard.earned(at:fraction).count }

    /// Calculated from filtered workout evidence, independent of reward eligibility quotas.
    public init(_ workout: WorkoutSummary, schedule: WorkoutPackSchedule? = nil) {
        fraction = workout.packProgress
        cardsGained = workout.eligible ? Self.cards(at:fraction) : 0
        locked = cardsGained >= 2
        milestones = workout.eligible ? schedule?.earned(at:fraction) ?? (cardsGained > 0 ? [.workout] : []) : []
    }
}

/// Local calendar day disposition after accounting for any completed make-up workout.
public enum Attendance: String, Codable, Sendable {
    case trained, plannedRest, shielded, unwell, missed, madeUp

    /// Apply once per calendar day in order.
    public func streak(after previous: Int) -> Int {
        switch self {
        case .shielded: return previous
        case .missed: return 0
        default: return previous + 1
        }
    }
}

/// Serializable once-only accounting. Settle chronologically on the app's inventory
/// transaction queue and persist returned packs in the same transaction as this ledger.
public struct RewardLedger: Codable, Sendable {
    private struct Settlement: Codable, Sendable {
        let week: Date
        var points: Double
    }

    private var highestAwarded: [Date: WeeklyTier] = [:]
    private var pending: [UUID: PackBank] = [:]
    private var settled: [UUID: Settlement] = [:], months: Set<Date> = []
    private var scores: [Date: Double] = [:], sessions: [Date: Int] = [:], golds: [Date: Int] = [:]

    /// No scores or rewards have been recorded.
    public init() { customSchedule = nil }

    /// Creates an empty ledger using the supplied standard-pack progress schedule.
    public init(schedule: WorkoutPackSchedule) {
        customSchedule = schedule
    }

    // Older and default saves omit this key.
    private let customSchedule: WorkoutPackSchedule?
    // Instrument configuration never arrives through an app backup.
    private var ladder = WeeklyRankLadder.v2
    private enum CodingKeys: String, CodingKey {
        case highestAwarded, pending, settled, months, scores, sessions, golds, customSchedule
    }
    package init(simulationSchedule: WorkoutPackSchedule?, ladder: WeeklyRankLadder) {
        self.customSchedule = simulationSchedule
        self.ladder = ladder
    }
    /// Eligible checkpointed workout cards, after daily quotas and rapid-log filtering.
    /// A card revealed before an undo stays counted here (the high-water mark); settlement uses the final progress.
    public func workoutCardsGained(id: UUID) -> Int {
        PackProgress.cards(at:pending[id]?.shownFraction ?? 0)
    }

    /// Whether the workout pack is locked (kept whatever way the workout ends), judged by the current progress
    /// rather than the high-water mark: an undo below 60 % unlocks it again.
    public func workoutPackLocked(id: UUID) -> Bool {
        PackProgress.cards(at:pending[id]?.fraction ?? 0) >= 2
    }

    // Key by civil date so travel within a calendar week does not duplicate rewards.
    private func dayKey(_ date: Date, calendar: Calendar) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        return utc.date(from: calendar.dateComponents([.year, .month, .day], from: date))!
    }

    private func weekStart(_ date: Date, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        let back = (calendar.component(.weekday, from: day) + 5) % 7
        return dayKey(calendar.date(byAdding: .day, value: -back, to: day)!, calendar: calendar)
    }

    /// Current total at the Monday containing date, including already settled sessions.
    public func weeklyPoints(at date: Date, calendar: Calendar) -> Double {
        scores[weekStart(date, calendar: calendar), default: 0]
    }

    /// Snapshot milestones while a workout is live. Persist this ledger with the
    /// workout for crash recovery. Only newly earned drops appear in the result.
    /// Completion-only card bonuses and random rolls are resolved at settlement.
    public mutating func recordProgress(id: UUID, score: ScoreBreakdown) -> [PackReason] {
        let w = score.workout
        guard settled[id] == nil, w.eligible else { return [] }
        let day = dayKey(w.end, calendar: w.calendar)
        let week = weekStart(w.end, calendar: w.calendar)
        guard sessions[day, default: 0] < Self.packWorkoutsPerDay else { return [] }
        let before = pending[id] ?? PackBank()
        var bank = before
        bank.fraction = max(bank.fraction, w.packProgress)
        bank.record = bank.record || ((w.measure(.records) ?? 0) > 0 && golds[week, default: 0] < 2)
        bank.upgrade = bank.upgrade || score.upgradeOnePack
        bank.extra =
            bank.extra
            || score.activeTraits.contains { bonus in
                bonus.results.contains { $0.effect.kind == .extraPack && $0.status == .fired }
            }
        pending[id] = bank
        let previous = before.reasons(for: customSchedule)
        return bank.reasons(for: customSchedule).filter { !previous.contains($0) }
    }

    /// After the user takes back a logged set: replace the live progress with `score` (the workout as it now
    /// stands), so a lowered fraction, an undone record or a lost bonus leaves no trace in the settlement.
    /// The cards already shown stay shown (`workoutCardsGained`), and logging again raises progress as usual.
    public mutating func rewindProgress(id: UUID, score: ScoreBreakdown) {
        guard settled[id] == nil else { return }
        let shown = pending.removeValue(forKey: id)?.shownFraction ?? 0
        _ = recordProgress(id: id, score: score)
        var bank = pending[id] ?? PackBank()
        bank.shown = max(shown, bank.fraction)
        pending[id] = bank
    }

    /// Settle earned progress/PR/bonus packs and all newly crossed weekly tiers.
    /// Replaying the same workout ID yields no additional score or packs.
    public mutating func settle<R: RandomNumberGenerator>(
        id: UUID, score: ScoreBreakdown,
        exit: WorkoutExit, using rng: inout R
    ) -> [EarnedPack] {
        guard settled[id] == nil else { return [] }
        _ = recordProgress(id: id, score: score)
        let bank = pending.removeValue(forKey: id) ?? PackBank()
        let w = score.workout
        let day = dayKey(w.end, calendar: w.calendar)
        let week = weekStart(w.end, calendar: w.calendar)
        settled[id] = Settlement(week: week, points: score.final)
        scores[week, default: 0] += score.final
        // DECISION: Imported/manual activities contribute to cardio and streak only.
        guard w.source == .tracked, w.eligible else { return [] }
        let traits = Trait.allCases.filter { trait in
            switch trait {
            case .leg: return (w.measure(.lowerSets) ?? 0) > 0
            case .upper: return (w.measure(.upperSets) ?? 0) > 0
            case .cardio: return w.minutes > 0
            case .blitz: return (w.measureFact(.zeroOvertime) ?? 0) > 0
            case .pr: return (w.measure(.records) ?? 0) > 0
            case .streak: return w.streakDays >= 7
            }
        }
        var rewards: [EarnedPack] = []
        let canKeep = w.unwellExit || exit == .automatic || bank.fraction >= 0.60
        let firstTwo = sessions[day, default: 0] < Self.packWorkoutsPerDay
        sessions[day, default: 0] += 1
        if firstTwo && canKeep {
            if let schedule = customSchedule {
                rewards = schedule.earned(at: bank.fraction).map { EarnedPack(pack: Pack(.standard, related: traits), reason: $0) }
            } else {
                let n = PackProgress.cards(at:bank.fraction)
                if n > 0 {
                    rewards = [EarnedPack(pack: Pack(bank.upgrade ? .advanced : .standard, related:traits,cardCount:n),reason:.workout)]
                }
            }
            if bank.record && golds[week, default: 0] < 2 {
                golds[week, default: 0] += 1
                rewards.append(EarnedPack(pack: Pack(.gold, related: traits), reason: .record))
            }
            if bank.extra
                || (score.extraPackChance > 0 && Double.random(in: 0..<1, using: &rng) < score.extraPackChance)
            {
                rewards.append(EarnedPack(pack: Pack(.standard, related: traits), reason: .extra))
            }
            if customSchedule != nil, bank.upgrade, let i = rewards.firstIndex(where: { $0.pack.type == .standard }) {
                rewards[i] = EarnedPack(pack: Pack(.advanced, related: traits), reason: rewards[i].reason)
            }
        }
        rewards += newlyEarnedTiers(in: week)
        return rewards
    }

    /// Reconcile a settled score after post-workout heart-rate backfill or a
    /// corrected log. Use the original deck. Only newly reached tiers pay out.
    public mutating func reviseScore(id: UUID, to score: ScoreBreakdown) -> [EarnedPack] {
        guard let prior = settled[id], prior.points != score.final else { return [] }
        scores[prior.week, default: 0] += score.final - prior.points
        settled[id] = Settlement(week: prior.week, points: score.final)
        return newlyEarnedTiers(in: prior.week)
    }

    private mutating func newlyEarnedTiers(in week: Date) -> [EarnedPack] {
        let reached = ladder.current(points: scores[week, default: 0])
        let previous = highestAwarded[week] ?? .bronze
        guard reached.rawValue > previous.rawValue else { return [] }
        highestAwarded[week] = reached
        return WeeklyTier.allCases.filter { $0.rawValue > previous.rawValue && $0.rawValue <= reached.rawValue }
            .map { _ in EarnedPack(pack: Pack(.advanced), reason: .tier) }
    }

    /// Evaluate the complete schedule for the month containing monthDate. Missing
    /// planned-day evidence fails eligibility. Shield, make-up and unwell days count.
    public mutating func monthReward(
        containing monthDate: Date, asOf date: Date, calendar: Calendar,
        plannedDays: [Date], attendance: [Date: Attendance]
    ) -> EarnedPack? {
        guard let month = calendar.dateInterval(of: .month, for: monthDate),
            let lastDay = calendar.date(byAdding: .day, value: -1, to: month.end),
            date >= lastDay, !months.contains(dayKey(month.start, calendar: calendar))
        else { return nil }
        let planned = Set(plannedDays.filter { $0 >= month.start && $0 < month.end }.map(calendar.startOfDay))
        let covered = Set(
            attendance.compactMap { time, state in
                [.trained, .madeUp, .unwell, .shielded].contains(state) ? calendar.startOfDay(for: time) : nil
            })
        guard !planned.isEmpty, planned.isSubset(of: covered) else { return nil }
        months.insert(dayKey(month.start, calendar: calendar))
        return EarnedPack(pack: Pack(.gold), reason: .attendance)
    }
}

extension RewardLedger {
    /// Whether the perfect-attendance gold pack of the month containing `date` was already paid.
    public func attendancePaid(month date: Date, calendar: Calendar) -> Bool {
        guard let month = calendar.dateInterval(of: .month, for: date) else { return false }
        return months.contains(dayKey(month.start, calendar: calendar))
    }

    /// Pay the perfect-attendance gold pack (reason `attendance`) of the month containing `date`, once per month.
    /// The caller decides the month is perfect (`DayLedger`, rulebook §5.5 v1.3); a second claim returns nil.
    public mutating func claimAttendance(month date: Date, calendar: Calendar) -> EarnedPack? {
        guard let month = calendar.dateInterval(of: .month, for: date),
            months.insert(dayKey(month.start, calendar: calendar)).inserted
        else { return nil }
        return EarnedPack(pack: Pack(.gold), reason: .attendance)
    }

    /// At most this many eligible workouts a day can pay a workout pack (the day's quota).
    public static let packWorkoutsPerDay = 2

    /// Eligible workouts already settled on the civil day of `date` (each one uses the day's pack quota, paid or not).
    /// Read-only; the home's "train again" paper reads it to say whether another workout today can still pay.
    public func eligibleWorkouts(onDayOf date: Date, calendar: Calendar) -> Int {
        sessions[dayKey(date, calendar: calendar), default: 0]
    }

    /// Previously accounted points, including a migrated workout; nil for an unpaid workout.
    public func settledPoints(for id: UUID) -> Double? { settled[id]?.points }

    /// Import a pre-ledger weekly total once while retaining its already-crossed tier high-water mark.
    public mutating func importWeek(at date: Date, points: Double, calendar: Calendar) {
        let key = weekStart(date, calendar: calendar)
        guard scores[key] == nil else { return }
        scores[key] = points
        highestAwarded[key] = ladder.current(points: points)
    }

    /// Preserve existing tracked-session daily quotas and recorded PR-pack usage after a store migration.
    public mutating func importHistory(id: UUID, at date: Date, eligible: Bool, earnedPR: Bool,
                                       points: Double, calendar: Calendar) {
        guard settled[id] == nil else { return }
        let week = weekStart(date, calendar: calendar)
        settled[id] = Settlement(week: week, points: points)
        if eligible { sessions[dayKey(date, calendar: calendar), default: 0] += 1 }
        if earnedPR { golds[week, default: 0] += 1 }
    }
}

/// TASK-036 Part B: why a finished workout pays no workout pack, so the loot page can say which rule applied.
public enum NoPackReason: String, Codable, Sendable, CaseIterable {
    /// Under the minimum effort (`WorkoutSummary.eligible`: 6 working sets or 10 minutes).
    case notEligible
    /// The day's two paying workouts are used.
    case dailyLimit
    /// Under the first threshold of the plan (25 %).
    case underQuarter
    /// Planned sets logged under 20 s apart took the progress under the line that would have paid.
    case rapidSets
    /// Ended by hand under 60 % (FINISH or END): the pack is void (the forgotten-workout save and an unwell exit keep it).
    case endedEarly
}

extension RewardLedger {
    /// The rule that keeps `id` from paying a workout pack if it is settled now with `score` and `exit`; nil when it
    /// would pay one (or was already settled). Call it before `settle`: it reads the same facts `settle` does (the
    /// eligibility, the day's quota, the banked and filtered progress, the 60 % rule) and changes nothing.
    public func noPackReason(id: UUID, score: ScoreBreakdown, exit: WorkoutExit) -> NoPackReason? {
        let w = score.workout
        guard settled[id] == nil, w.source == .tracked else { return nil }
        guard w.eligible else { return .notEligible }
        guard sessions[dayKey(w.end, calendar: w.calendar), default: 0] < Self.packWorkoutsPerDay else { return .dailyLimit }
        let schedule = customSchedule ?? .standard
        // `settle` pays on the banked progress (the live high of `recordProgress`, rewound by undo) or the final one.
        let paid = max(pending[id]?.fraction ?? 0, w.packProgress)
        // The same workout with no rapid-log filter.
        let unfiltered = max(paid, max(0, min(1, w.completionFraction)))
        // `settle` keeps the pack only from 60 %, unless the workout was left (forgotten) or ended unwell.
        let pays = { (fraction: Double) in
            !schedule.earned(at: fraction).isEmpty && (w.unwellExit || exit == .automatic || fraction >= 0.60)
        }
        if pays(paid) { return nil }
        // Rapid sets are the reason only when the same workout without the filter would have paid.
        if pays(unfiltered) { return .rapidSets }
        return schedule.earned(at: paid).isEmpty ? .underQuarter : .endedEarly
    }
}
