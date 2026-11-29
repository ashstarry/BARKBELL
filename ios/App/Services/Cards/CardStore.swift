// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import Observation
import OpenGymCore
import SwiftData

/// Main-actor transaction boundary for the binder, current deck and earned packs.
@Observable @MainActor final class CardStore {
    let catalog: CardCatalog
    let exercises: ExerciseCatalogue
    let container: ModelContainer
    let now: () -> Date
    let calendar: Calendar
    private let seed: UInt64
    @ObservationIgnored var beforeSave: (() throws -> Void)?

    private(set) var collection = CardCollection()
    private(set) var deck: Deck
    private(set) var slotIDs: [String?] = [nil, nil, nil]
    private(set) var deckLocked = false
    private(set) var waitingPacks: [CardPackPreview] = []
    private(set) var presetIDs: [CardDeckPreset: [String]] = [:]

    init(container: ModelContainer, seed: UInt64? = nil, now: @escaping () -> Date = AppClock.now,
         calendar: Calendar = .current) throws {
        self.container = container
        self.now = now
        self.calendar = calendar
        self.seed = seed ?? UInt64.random(in: .min ... .max)
        catalog = try CardCatalog()
        exercises = try ExerciseCatalogue()
        deck = try Deck(snapshot: [], catalog: catalog)
        try refresh()
    }

    /// Re-read the durable store after backup import, onboarding or an external workout edit.
    func refresh() throws { try transaction { _ in } }

    @discardableResult
    func transaction<T>(_ change: (CardInventoryTransaction) throws -> T) throws -> T {
        let tx = try CardInventoryTransaction(container: container, catalog: catalog, seed: seed, calendar: calendar)
        do {
            let value = try change(tx)
            let resolved = try tx.currentDeck()
            let locked = try tx.isLocked()
            let waiting = try tx.ordered(tx.packs.filter { $0.state == "available" }).map(tx.preview)
            try tx.persistJournal()
            if tx.context.hasChanges {
                try beforeSave?()
                try tx.context.save()
            }
            collection = tx.collection
            deck = resolved
            slotIDs = tx.slotIDs
            deckLocked = locked
            waitingPacks = waiting
            presetIDs = Dictionary(uniqueKeysWithValues: tx.journal.presets.compactMap { key, ids in
                CardDeckPreset(rawValue: key).map { ($0, ids.compactMap { $0 }) }
            })
            return value
        } catch {
            tx.context.rollback()
            throw error
        }
    }

    private func editDeck(_ edit: (CardInventoryTransaction) throws -> Void) throws {
        try transaction { tx in
            guard !(try tx.isLocked()) else { throw CardStoreError.deckLocked }
            try edit(tx)
            tx.journal.starterDeck = []
        }
    }

    func equip(_ cardID: String, in slot: Int) throws {
        guard (0..<3).contains(slot) else { throw CardError.invalidDeck }
        try editDeck { tx in
            var ids = tx.slotIDs
            if let old = ids.firstIndex(of: cardID) { ids.swapAt(old, slot) }
            else { ids[slot] = cardID }
            try tx.replaceSlots(ids)
        }
    }

    func clear(slot: Int) throws {
        guard (0..<3).contains(slot) else { throw CardError.invalidDeck }
        try editDeck { tx in
            var ids = tx.slotIDs
            ids[slot] = nil
            try tx.replaceSlots(ids)
        }
    }

    func setWish(_ cardID: String?) throws {
        try transaction { tx in
            guard let profile = tx.profile else { throw CardStoreError.missingProfile }
            if let cardID, catalog[cardID] == nil { throw CardError.unknownCard }
            tx.collection.wish(for: cardID.flatMap { catalog[$0] })
            profile.wishCardNumber = cardID.flatMap(Int.init)
            profile.wishPacksOpened = tx.collection.misses
        }
    }

    func autoPick() throws {
        try editDeck { tx in
            let target = try representativeWorkout(in: tx, for: nil)
            try tx.replaceSlots(Self.optimalIDs(for: target, collection: tx.collection, catalog: catalog))
        }
    }

    func applyPreset(_ preset: CardDeckPreset) throws {
        try editDeck { tx in
            if let saved = tx.journal.presets[preset.rawValue] {
                try tx.replaceSlots(saved)
            } else {
                let target = try representativeWorkout(in: tx, for: preset)
                let best = try Self.optimalIDs(for: target, collection: tx.collection, catalog: catalog)
                try tx.replaceSlots(best)
                tx.journal.presets[preset.rawValue] = tx.slotIDs
            }
        }
    }

    func savePreset(_ preset: CardDeckPreset) throws {
        try editDeck { tx in tx.journal.presets[preset.rawValue] = tx.slotIDs }
    }

    /// Exhaustive search over owned combinations, including cross-card faction thresholds.
    /// Lexicographic card IDs break equal-score ties, independently of SwiftData fetch order.
    static func optimalIDs(for workout: WorkoutSummary, collection: CardCollection,
                           catalog: CardCatalog) throws -> [String] {
        let owned = catalog.cards.filter { collection.progress($0.id).star != nil }
        guard owned.count > 3 else { return owned.map(\.id) }
        func score(_ ids: [String]) throws -> ScoreBreakdown {
            let deck = try Deck(ids: ids, collection: collection, catalog: catalog)
            return ScoreEngine.score(workout, deck: deck)
        }
        // A card's evaluated operands depend only on its own stars and this workout.
        // Faction operands depend only on faction and piece count, including the three-piece replacement.
        let base = try score([]).base
        let effects = try owned.map { try score([$0.id]).contributions[0].results }
        var pairs: [Trait: [EffectResult]] = [:], triples: [Trait: [EffectResult]] = [:]
        for (trait, members) in Dictionary(grouping: owned, by: \.trait) where members.count >= 2 {
            pairs[trait] = try score(members.prefix(2).map(\.id)).activeTraits.first?.results
            if members.count >= 3 { triples[trait] = try score(members.prefix(3).map(\.id)).activeTraits.first?.results }
        }
        var best: [String] = [], maximum = -Double.infinity
        for i in 0..<(owned.count - 2) {
            var first = ScoreOperands(base: base)
            first.apply(effects[i])
            let a = owned[i].trait
            for j in (i + 1)..<(owned.count - 1) {
                var prefix = first
                prefix.apply(effects[j])
                let b = owned[j].trait
                for k in (j + 1)..<owned.count {
                    var total = prefix
                    total.apply(effects[k])
                    let c = owned[k].trait
                    if a == b { total.apply((a == c ? triples[a] : pairs[a]) ?? []) }
                    else if a == c || b == c { total.apply(pairs[c] ?? []) }
                    if total.final > maximum {
                        maximum = total.final
                        best = [owned[i].id, owned[j].id, owned[k].id]
                    }
                }
            }
        }
        return best
    }

    /// Called at the first logged set or the start of timed cardio. Empty decks are locked too.
    func lockDeck(for workoutID: UUID) throws {
        try transaction { tx in
            let workout = try tx.workout(workoutID)
            guard workout.endedAt == nil else { throw CardStoreError.invalidState }
            _ = try frozenDeck(workout, in: tx)
        }
    }

    func frozenDeck(_ workout: WorkoutSession, in tx: CardInventoryTransaction) throws -> Deck {
        if !workout.lockedCardNumbers.isEmpty || tx.journal.locks.contains(workout.id) {
            guard workout.lockedCardNumbers.count == workout.lockedCardStars.count else { throw CardError.invalidDeck }
            return try Deck(snapshot: zip(workout.lockedCardNumbers, workout.lockedCardStars).map { number, level in
                guard let star = Star(rawValue: level) else { throw CardError.invalidDeck }
                return (CardInventoryTransaction.cardID(number), star)
            }, catalog: catalog)
        }
        let snapshot = try tx.currentDeck()
        workout.lockedCardNumbers = snapshot.cards.compactMap { Int($0.card.id) }
        workout.lockedCardStars = snapshot.cards.map { $0.star.rawValue }
        tx.journal.locks.insert(workout.id)
        return snapshot
    }

    /// Optional logger checkpoint: preserve measured rest, substitutions and earned thresholds for crash recovery.
    func recordProgress(workoutID: UUID, summary: WorkoutSummary) throws {
        try transaction { tx in
            let session = try tx.workout(workoutID)
            guard try tx.storedResult(workoutID) == nil else { return }
            let score = try ScoreEngine.score(summary, deck: frozenDeck(session, in: tx))
            _ = tx.journal.ledger.recordProgress(id: workoutID, score: score)
            tx.journal.liveEvidence[workoutID] = summary
        }
    }

    func grantStarterGift(focus: [Trait] = []) throws -> [CardPackPreview] {
        try transaction { tx in
            guard tx.profile != nil else { throw CardStoreError.missingProfile }
            if tx.journal.starterIDs.isEmpty {
                if let gift = try tx.opener.reserveStarter(focus: focus, collection: &tx.collection, using: &tx.journal.rng) {
                    let date = now()
                    for (index, cards) in gift.packs.enumerated() {
                        let id = try tx.enqueue(cards, pack: Pack(.standard, related: focus), reason: "starter",
                                                workoutID: nil, date: date, index: index)
                        tx.journal.starterIDs.append(id)
                    }
                    if tx.slotIDs.allSatisfy({ $0 == nil }) { tx.journal.starterDeck = gift.deck.cards.map { $0.card.id } }
                }
            }
            let pending = tx.packs.filter { tx.journal.starterIDs.contains($0.id) && $0.state == "available" }
            return try tx.ordered(pending).map(tx.preview)
        }
    }

    /// Opening commits pulls and star transitions before the first card is animated.
    func open(packID: UUID) throws -> CardPackReveal {
        try transaction { tx in
            guard let pack = tx.packs.first(where: { $0.id == packID }),
                  let record = tx.receipts[packID] else { throw CardStoreError.missingPack }
            if let data = record.opened {
                return try CardPackReveal(pack: tx.preview(pack), cards: tx.decoder.decode([CardRevealItem].self, from: data))
            }
            guard pack.state == "available" else { throw CardStoreError.invalidState }
            var animationBinder = tx.collection
            let sealed = try tx.decoder.decode([CardCopy].self, from: record.sealed)
            let starter = tx.journal.starterIDs.contains(packID)
            let otherStarterCards = starter ? try tx.journal.starterIDs.filter { $0 != packID }.flatMap(tx.reservedOrOpenedCards) : nil
            let pulls = try tx.opener.openSealed(sealed, type: tx.packType(pack), otherStarterCards: otherStarterCards,
                                                 collection: &tx.collection)
            let items = try pulls.map { copy -> CardRevealItem in
                let before = animationBinder.progress(copy.id)
                try animationBinder.receive(copy, catalog: catalog)
                let after = animationBinder.progress(copy.id)
                guard let star = after.star else { throw CardStoreError.invalidState }
                return CardRevealItem(copy: copy, beforeCopies: before.copies, afterCopies: after.copies,
                                      previousStar: before.star, star: star)
            }
            try tx.writeOwnership(Set(pulls.map(\.id)))
            pack.openedAt = now()
            pack.state = "opened"
            record.opened = try tx.encoder.encode(items)
            if starter, !tx.journal.starterDeck.isEmpty, !(try tx.isLocked()) {
                let complete = tx.journal.starterIDs.allSatisfy { tx.receipts[$0]?.opened != nil }
                if complete {
                    let opened = try tx.journal.starterIDs.map(tx.reservedOrOpenedCards)
                    let focus = pack.eligibleTraits.compactMap(Trait.init(rawValue:))
                    tx.journal.starterDeck = try tx.opener.starterDeck(packs: opened, focus: focus, collection: tx.collection)
                        .cards.map { $0.card.id }
                }
                var slots = tx.slotIDs
                for (index, id) in tx.journal.starterDeck.enumerated() where tx.collection.progress(id).star != nil {
                    slots[index] = id
                }
                try tx.replaceSlots(slots)
            }
            return try CardPackReveal(pack: tx.preview(pack), cards: items)
        }
    }

    /// One ID is the public seam from the training logger into the three-beat result.
    func settle(workoutID: UUID) throws -> CardWorkoutResult {
        try transaction { tx in
            if let paid = try tx.storedResult(workoutID) { return try result(workoutID, paid, tx) }
            return try settle(try tx.workout(workoutID), in: tx, sample: false)
        }
    }

    private func result(_ id: UUID, _ paid: SettledCardWorkout, _ tx: CardInventoryTransaction) throws -> CardWorkoutResult {
        let packs = tx.ordered(tx.packs.filter { $0.workoutID == id && tx.receipts[$0.id] != nil })
        var result = try CardWorkoutResult(workoutID: id, name: paid.name, score: ScoreEngine.score(paid.summary, deck: paid.deck),
                                           weeklyBefore: paid.weeklyBefore, weeklyAfter: paid.weeklyAfter, packs: packs.map(tx.preview))
        if let workout = try? tx.workout(id) {
            result.loggedSets = workout.loggedWorkingSets
            result.filledSets = workout.filledWorkingSets
        }
        result.noPack = paid.noPack
        return result
    }

    /// Pay a finished workout once. `attendanceMonth`: the training side decided this workout completes a perfect
    /// month (rulebook §5.5 v1.3); its gold pack is paid with the workout unless the month was already paid.
    func settle(_ workout: WorkoutSession, in tx: CardInventoryTransaction, sample: Bool, attendanceMonth: Date? = nil)
        throws -> CardWorkoutResult
    {
        guard let end = workout.endedAt else { throw CardStoreError.unfinishedWorkout }
        let snapshot = try frozenDeck(workout, in: tx)
        var evidence = try settlementEvidence(for: workout, in: tx)
        if let facts = tx.workoutFacts[workout.id] { evidence.apply(facts) }
        evidence.end = end
        evidence.completionFraction = workout.completionFraction
        if workout.outcome == "unwell" { evidence.unwellExit = true }
        let score = ScoreEngine.score(evidence, deck: snapshot)
        let before = tx.journal.ledger.weeklyPoints(at: end, calendar: calendar)
        // DECISION: old score rows predate replay receipts. Rebuild their display evidence without paying again
        // or substituting a new estimate for the historical points charged to that week.
        if let original = tx.journal.ledger.settledPoints(for: workout.id) {
            let paid = SettledCardWorkout(name: workout.name, summary: evidence, deck: snapshot,
                                         weeklyBefore: max(0, before - original), weeklyAfter: before)
            return try saveResult(workout, paid: paid, in: tx)
        }
        let exit: WorkoutExit = switch workout.outcome {
        case "automatic", "autoSaved": .automatic
        case "abandoned": .abandoned
        default: .finished
        }
        // TASK-036: the rule that keeps the workout pack away, read from the ledger before it settles.
        let noPack = tx.journal.ledger.noPackReason(id: workout.id, score: score, exit: exit)
        var rewardRNG = tx.journal.rng
        var earned = tx.journal.ledger.settle(id: workout.id, score: score, exit: exit, using: &rewardRNG)
        tx.journal.rng = rewardRNG
        if evidence.source == .tracked, let month = attendanceMonth,
            let gold = tx.journal.ledger.claimAttendance(month: month, calendar: Self.gregorian(calendar))
        {
            earned.append(gold)
        }
        for (index, reward) in earned.enumerated() {
            var cards = tx.opener.seal(reward.pack, using: &tx.journal.rng)
            #if DEBUG
            // DECISION: the explicit sample workout demonstrates a star-up using a genuine engine roll.
            // Real sessions consume exactly one draw per drop.
            if sample && index == 0 && catalog.cards.contains(where: { [2, 5].contains(tx.collection.progress($0.id).copies) }) {
                for _ in 0..<2_048 {
                    if cards.contains(where: { [2, 5].contains(tx.collection.progress($0.id).copies) }) { break }
                    cards = tx.opener.seal(reward.pack, using: &tx.journal.rng)
                }
            }
            #endif
            _ = try tx.enqueue(cards, pack: reward.pack, reason: reward.reason.rawValue, workoutID: workout.id, date: end, index: index)
        }
        let after = tx.journal.ledger.weeklyPoints(at: end, calendar: calendar)
        let day = calendar.startOfDay(for: end)
        let monday = calendar.date(byAdding: .day, value: -((calendar.component(.weekday, from: day) + 5) % 7), to: day)!
        let week = try tx.context.fetch(FetchDescriptor<WeeklyScore>()).first { calendar.isDate($0.weekStart, inSameDayAs: monday) }
        let weekly = week ?? WeeklyScore()
        if week == nil { tx.context.insert(weekly); weekly.weekStart = monday }
        weekly.points = Int(after.rounded())
        if earned.contains(where: { $0.reason == .tier }) { weekly.rewardClaimed = true }
        workout.score = Int(score.final.rounded())
        let paid = SettledCardWorkout(name: workout.name, summary: evidence, deck: snapshot, weeklyBefore: before, weeklyAfter: after,
                                      noPack: noPack)
        return try saveResult(workout, paid: paid, in: tx)
    }

    private func saveResult(_ workout: WorkoutSession, paid: SettledCardWorkout, in tx: CardInventoryTransaction) throws -> CardWorkoutResult {
        let receipt = CardSettlementReceipt()
        receipt.id = workout.id
        receipt.payload = try tx.encoder.encode(paid.withoutHealthData)
        tx.context.insert(receipt)
        tx.journal.locks.remove(workout.id)
        tx.journal.liveEvidence.removeValue(forKey: workout.id)
        return try result(workout.id, paid, tx)
    }
}

extension CardStore {
    /// Months and weeks of the training rules are Gregorian in the user's time zone (as the Log and Plan draw them).
    static func gregorian(_ base: Calendar) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = base.timeZone
        return result
    }
}
