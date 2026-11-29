// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData

/// One short-lived unit of work. No model references or provisional rewards escape before save succeeds.
@MainActor final class CardInventoryTransaction {
    let context: ModelContext
    let catalog: CardCatalog
    let calendar: Calendar
    let profile: UserProfile?
    let opener: PackOpener
    let journalRow: CardRewardJournal
    private var journalChanged = false
    var journal: CardJournalPayload { didSet { journalChanged = true } }
    var collection: CardCollection
    var slots: [DeckSlot]
    var packs: [CardPack]
    var receipts: [UUID: CardPackReceipt]
    /// Training facts for workouts scored in this transaction (never stored here; replays use the receipt).
    var workoutFacts: [UUID: CardWorkoutFacts] = [:]
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    init(container: ModelContainer, catalog: CardCatalog, seed: UInt64, calendar: Calendar) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        self.context = context
        self.catalog = catalog
        self.calendar = calendar
        opener = PackOpener(catalog: catalog)
        profile = try context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.id)])).first
        slots = try context.fetch(FetchDescriptor<DeckSlot>(sortBy: [SortDescriptor(\.position), SortDescriptor(\.id)]))
        packs = try context.fetch(FetchDescriptor<CardPack>(sortBy: [SortDescriptor(\.earnedAt), SortDescriptor(\.id)]))
        receipts = [:]
        for row in try context.fetch(FetchDescriptor<CardPackReceipt>()) {
            guard receipts.updateValue(row, forKey: row.id) == nil else { throw CardStoreError.invalidState }
        }
        let journals = try context.fetch(FetchDescriptor<CardRewardJournal>())
        guard journals.count <= 1 else { throw CardStoreError.invalidState }
        if let record = journals.first {
            journalRow = record
            journal = try decoder.decode(CardJournalPayload.self, from: record.payload)
        } else {
            journalRow = CardRewardJournal()
            // The app has one local gym. Keep its backup identity stable across first launch and recovery.
            journalRow.id = UUID(uuidString: "87D14BC9-F406-4343-94AE-9AE2AD21F540")!
            journal = CardJournalPayload(seed: seed)
            for week in try context.fetch(FetchDescriptor<WeeklyScore>()) {
                journal.ledger.importWeek(at: week.weekStart, points: Double(week.points), calendar: calendar)
            }
            let history = try context.fetch(FetchDescriptor<WorkoutSession>())
            for workout in history where workout.score > 0 && workout.endedAt != nil {
                let gold = packs.contains { $0.workoutID == workout.id && $0.source == PackReason.record.rawValue }
                journal.ledger.importHistory(id: workout.id, at: workout.endedAt!, eligible: true,
                                             earnedPR: gold, points: Double(workout.score), calendar: calendar)
            }
        }
        var holdings: [String: (copies: Int, foils: Int, foilUnlocked: Bool)] = [:]
        for row in try context.fetch(FetchDescriptor<CardOwnership>()) {
            let id = Self.cardID(row.cardNumber)
            let old = holdings[id] ?? (0, 0, false)
            holdings[id] = (old.copies + row.copies, old.foils + row.foilCopies, old.foilUnlocked || row.hasEverOwnedFoil)
        }
        collection = try CardCollection(holdings: holdings, wishID: profile?.wishCardNumber.map(Self.cardID),
                                        misses: profile?.wishPacksOpened ?? 0,
                                        starterGranted: !journal.starterIDs.isEmpty, catalog: catalog)
        // A merge from an older backup can restore the old state column, but a durable opening receipt wins.
        for pack in packs where receipts[pack.id]?.opened != nil && pack.state != "opened" { pack.state = "opened" }
        // Previously earned packs had no seal. Freeze it once, before their first inventory presentation.
        for (position, pack) in packs.enumerated() where pack.state == "available" && receipts[pack.id] == nil {
            let type = try packType(pack)
            let cards = opener.seal(Pack(type, related: pack.eligibleTraits.compactMap(Trait.init(rawValue:))),
                                    using: &journal.rng)
            try storeSeal(cards, for: pack, position: position)
        }
    }

    static func cardID(_ number: Int) -> String { String(format: "%03d", number) }

    func packType(_ pack: CardPack) throws -> PackType {
        guard let type = PackType(rawValue: pack.kind) else { throw CardStoreError.invalidState }
        return type
    }

    var slotIDs: [String?] {
        (0..<3).map { index in slots.first { $0.position == index }?.cardNumber.map(Self.cardID) }
    }

    func currentDeck() throws -> Deck {
        try Deck(ids: slotIDs.compactMap { $0 }, collection: collection, catalog: catalog)
    }

    func isLocked() throws -> Bool {
        try context.fetch(FetchDescriptor<WorkoutSession>()).contains { session in
            session.endedAt == nil && session.outcome == "active" &&
                (journal.locks.contains(session.id) || !session.lockedCardNumbers.isEmpty)
        }
    }

    func replaceSlots(_ ids: [String?]) throws {
        guard ids.count <= 3 else { throw CardError.invalidDeck }
        _ = try Deck(ids: ids.compactMap { $0 }, collection: collection, catalog: catalog)
        for index in 0..<3 {
            let row: DeckSlot
            if let existing = slots.first(where: { $0.position == index }) { row = existing }
            else { row = DeckSlot(); row.position = index; context.insert(row); slots.append(row) }
            row.cardNumber = index < ids.count ? ids[index].flatMap(Int.init) : nil
        }
    }

    func workout(_ id: UUID) throws -> WorkoutSession {
        var query = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })
        query.fetchLimit = 1
        guard let row = try context.fetch(query).first else { throw CardStoreError.missingWorkout }
        return row
    }

    func storedResult(_ id: UUID) throws -> SettledCardWorkout? {
        var query = FetchDescriptor<CardSettlementReceipt>(predicate: #Predicate { $0.id == id })
        query.fetchLimit = 1
        return try context.fetch(query).first.map { try decoder.decode(SettledCardWorkout.self, from: $0.payload) }
    }

    func reservedOrOpenedCards(_ id: UUID) throws -> [CardCopy] {
        guard let row = receipts[id] else { throw CardStoreError.missingReceipt }
        if let opened = row.opened { return try decoder.decode([CardRevealItem].self, from: opened).map(\.copy) }
        return try decoder.decode([CardCopy].self, from: row.sealed)
    }

    func preview(_ pack: CardPack) throws -> CardPackPreview {
        guard let row = receipts[pack.id] else { throw CardStoreError.missingReceipt }
        let seal = try decoder.decode([CardCopy].self, from:row.sealed)
        guard let first = seal.first else { throw CardStoreError.invalidState }
        return CardPackPreview(id: pack.id, workoutID: pack.workoutID, type: try packType(pack),
                               reason: PackReason(rawValue: pack.source), firstCard: first, opened: pack.state == "opened", cardCount: seal.count)
    }

    func ordered(_ rows: [CardPack]) -> [CardPack] {
        Self.inAwardOrder(rows, receipts:receipts)
    }

    static func inAwardOrder(_ rows: [CardPack], receipts: [UUID:CardPackReceipt]) -> [CardPack] {
        rows.sorted {
            if $0.earnedAt != $1.earnedAt { return $0.earnedAt < $1.earnedAt }
            let left = receipts[$0.id]?.position ?? 0, right = receipts[$1.id]?.position ?? 0
            return left == right ? $0.id.uuidString < $1.id.uuidString : left < right
        }
    }

    func storeSeal(_ cards: [CardCopy], for pack: CardPack, position: Int) throws {
        let row = CardPackReceipt()
        row.id = pack.id
        row.position = position
        row.sealed = try encoder.encode(cards)
        receipts[row.id] = row
        context.insert(row)
    }

    func enqueue(_ cards: [CardCopy], pack: Pack, reason: String, workoutID: UUID?, date: Date, index: Int) throws -> UUID {
        let row = CardPack()
        row.kind = pack.type.rawValue
        row.state = "available"
        row.source = reason
        row.eligibleTraits = pack.related.map(\.rawValue)
        row.workoutID = workoutID
        row.earnedAt = date
        context.insert(row)
        packs.append(row)
        try storeSeal(cards, for: row, position: index)
        return row.id
    }

    func writeOwnership(_ ids: Set<String>) throws {
        let existing = try context.fetch(FetchDescriptor<CardOwnership>())
        for id in ids {
            guard let number = Int(id) else { throw CardError.unknownCard }
            let matching = existing.filter { $0.cardNumber == number }.sorted { $0.id.uuidString < $1.id.uuidString }
            let row = matching.first ?? CardOwnership()
            if matching.isEmpty { context.insert(row); row.cardNumber = number }
            let progress = collection.progress(id)
            row.copies = progress.copies
            row.foilCopies = progress.foils
            row.hasEverOwnedFoil = progress.foilUnlocked
            for redundant in matching.dropFirst() { context.delete(redundant) }
        }
        profile?.wishPacksOpened = collection.misses
    }

    func persistJournal() throws {
        // A read of the empty onboarding gate must not turn it into a non-empty gym.
        guard profile != nil || !packs.isEmpty || context.hasChanges || journalRow.modelContext != nil else { return }
        guard journalChanged || journalRow.modelContext == nil else { return }
        if journalRow.modelContext == nil { context.insert(journalRow) }
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(journal.withoutHealthData)
        if journalRow.payload != data { journalRow.payload = data }
    }
}
