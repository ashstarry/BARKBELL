// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import Foundation

enum CardDeckPreset: String, CaseIterable, Codable { case leg, upper, cardio }

struct CardPackPreview: Identifiable {
    let id: UUID
    let workoutID: UUID?
    let type: PackType
    let reason: PackReason?
    let firstCard: CardCopy
    let opened: Bool
    var cardCount: Int = 3
}

struct CardWorkoutResult {
    let workoutID: UUID
    let name: String
    let score: ScoreBreakdown
    let weeklyBefore, weeklyAfter: Double
    let packs: [CardPackPreview]
    /// Working sets the user logged in this workout, and those filled in from the plan when it was ended.
    var loggedSets = 0, filledSets = 0
    /// TASK-036: the rule that kept this workout from paying a workout pack (nil: it paid one, or the reason was not
    /// recorded at settlement).
    var noPack: NoPackReason?
}

/// Facts about a workout that only the training side knows, fed into its card evidence (TASK-012 Part F).
struct CardWorkoutFacts: Equatable {
    /// #039 Sunday Closer: the workout completed the last session of a week with no missed day.
    var perfectWeekEnd = false
    /// #058 Bass Boosted: a headphone or Bluetooth output was seen during the workout.
    var headphones = false
    /// #040 Gym Bro Envoy: the plan was shared this calendar month. (Trading and posting are not built yet.)
    var sharedPlanThisMonth = false
}

struct CardRevealItem: Codable {
    let copy: CardCopy
    let beforeCopies, afterCopies: Int
    let previousStar: Star?
    let star: Star
    var starUp: Bool { previousStar.map { star.rawValue > $0.rawValue } ?? false }
}

struct CardPackReveal {
    let pack: CardPackPreview
    let cards: [CardRevealItem]
}

enum CardStoreError: Error {
    case missingWorkout, unfinishedWorkout, missingPack, missingProfile, missingReceipt, invalidState, deckLocked
}

/// Stored separately from the workout log: result replay is independent of future edits, language and draws.
struct SettledCardWorkout: Codable {
    let name: String
    let summary: WorkoutSummary
    let deck: Deck
    let weeklyBefore, weeklyAfter: Double
    /// TASK-036: why no workout pack was paid, decided at settlement (absent in receipts written before).
    var noPack: NoPackReason? = nil
}

struct CardJournalPayload: Codable {
    var ledger = RewardLedger()
    var rng: SeededCardGenerator
    var presets: [String: [String?]] = [:]
    var starterIDs: [UUID] = []
    var starterDeck: [String] = []
    var locks: Set<UUID> = []
    var liveEvidence: [UUID: WorkoutSummary] = [:]

    init(seed: UInt64) { rng = SeededCardGenerator(seed: seed) }

    /// FIXLIST-002: what is saved (the journal syncs): live evidence without health data.
    var withoutHealthData: CardJournalPayload {
        var copy = self
        copy.liveEvidence = liveEvidence.mapValues(\.withoutHealthData)
        return copy
    }
}

extension SettledCardWorkout {
    /// FIXLIST-002: what is saved (the settlement receipt syncs): the evidence without health data.
    var withoutHealthData: SettledCardWorkout {
        SettledCardWorkout(name: name, summary: summary.withoutHealthData, deck: deck, weeklyBefore: weeklyBefore,
                           weeklyAfter: weeklyAfter, noPack: noPack)
    }
}

extension WorkoutSummary {
    /// FIXLIST-002 (Guideline 5.1.3): card journals and settlement receipts sync to iCloud, so the evidence they keep
    /// never carries health data. The app sets neither field today; a card condition that needs sleep hours or a
    /// Health heart-rate average must get them at scoring time from device-only state.
    var withoutHealthData: WorkoutSummary {
        var copy = self
        copy.sleepHours = nil
        for index in copy.cardio.indices { copy.cardio[index].healthAverageBPM = nil }
        return copy
    }
}
