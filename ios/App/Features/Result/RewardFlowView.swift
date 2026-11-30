// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import SwiftData
import CardEngine
import CoachDirector
import BarkbellData
import DesignSystem

/// The logger passes its persisted workout ID. Onboarding passes .starter after the week reveal.
struct RewardFlowView: View {
    let route: RewardRoute
    let onCards: () -> Void
    @Environment(CardStore.self) private var store
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(CoachSession.self) private var coachSession
    @Environment(TrainingStore.self) private var training
    @Environment(CourtesyQueue.self) private var courtesy: CourtesyQueue?
    @Environment(ReviewPrompt.self) private var review: ReviewPrompt?
    @Query private var profiles: [UserProfile]
    @SoundFX private var effects

    private enum Page { case loading, workout, payout, loot, shelf, pack, star, done }
    @State private var page: Page = .loading
    @State private var result: CardWorkoutResult?
    @State private var previews: [CardPackPreview] = []
    @State private var queue: [UUID] = []
    @State private var receipt: CardPackReveal?
    @State private var stars: [CardRevealItem] = []
    @State private var queueCount = 0
    @State private var lastLine: String?
    @State private var packLineUsed = false
    @State private var finishMoment: CoachMoment?
    @State private var problem = false
    /// After an unwell exit: the Rest Shield offer over the first beat (while the store offers one).
    @State private var shieldOffer = false
    /// TASK-025: arriving from FINISH, the logger's closed panel opens onto the result.
    @State private var arriving: Bool
    /// TASK-025: the page a wipe between steps is carrying the result to (switched when the panel covers).
    @State private var wipeTarget: Page?
    /// What changes with the page, applied at the same moment (the next pack, the star-up's line).
    @State private var wipeApply: (() -> Void)?
    @State private var wipes = 0

    init(route: RewardRoute, onCards: @escaping () -> Void) {
        self.route = route
        self.onCards = onCards
        _arriving = State(initialValue: ResultEntrance.take(route))
    }

    private var isStarter: Bool { if case .starter = route { return true }; return false }
    private var available: [CardPackPreview] {
        previews.filter { preview in store.waitingPacks.contains { $0.id == preview.id } }
    }

    var body: some View {
        ZStack {
            BBColor.background.ignoresSafeArea()
            switch page {
            case .loading:
                ProgressView().tint(BBColor.lime).task { begin() }
            case .workout:
                if let result {
                    WorkoutBeat(result: result, weightUnit: profiles.first?.weightUnit ?? "kg", next: { go(.payout) })
                }
            case .payout:
                if let result { PayoutBeat(result: result, next: { coachSession.playFinish(finishMoment); go(.loot) }) }
            case .loot:
                RewardLootView(packs: available, catalog: store.catalog, coach: finishMoment?.text,
                               openOne: { startQueue([$0]) }, openAll: { startQueue(available) }, finish: finish,
                               // TASK-036: why no pack, only when this workout paid none (packs opened earlier keep the old line).
                               noPack: result.flatMap { $0.packs.isEmpty ? $0.noPack : nil })
            case .shelf:
                RewardShelf(packs: available, catalog: store.catalog, starter: isStarter,
                            openOne: { startQueue([$0]) }, openAll: { startQueue(available) }, finish: finish)
            case .pack:
                if let receipt {
                    PackOpeningView(reveal: receipt, catalog: store.catalog,
                                    index: queueCount - queue.count, total: queueCount,
                                    line: coachSession.revealed(lastLine), another: !queue.isEmpty,
                                    onReveal: coachForCard, next: completePack,
                                    nextKey: stars.isEmpty && queue.isEmpty ? .big : .none)
                        .id(receipt.pack.id)
                }
            case .star:
                if let first = stars.first, let card = store.catalog[first.copy.id] {
                    StarUpBeat(card: card, item: first, line: coachSession.revealed(lastLine), next: finishStar,
                               continueKey: stars.count <= 1 && queue.isEmpty ? .big : .none)
                        .id("\(first.copy.id)-\(first.afterCopies)")
                }
            case .done where isStarter:
                // b26: the starter route ends on the plan (deck, first session, reminder, coach, watch).
                StarterGuideView(finish: finish)
            case .done:
                RewardPage(title: "In the binder.", footer: {
                    RewardAction("Go to cards", id: "reward.done", action: finish)
                }) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 76)).foregroundStyle(BBColor.lime)
                        .accessibilityHidden(true)
                    Text("Your cards are saved.").font(BBFont.body)
                }
            }
        }
        .foregroundStyle(BBColor.text)
        // VOICE-003: nobody talks outside a workout: leaving the results or packs stops the coach softly.
        .onDisappear { coachSession.leaveFlow() }
        // b26: the starter guide has one way on, SEE YOU AT THE GYM (no ✕).
        .overlay(alignment: .topTrailing) { if !(isStarter && page == .done) { ResultCloseKey { dismiss() } } }
        // TASK-025: the steps change behind a diagonal panel wipe; the result arrives from FINISH the same way.
        .overlay {
            if let target = wipeTarget {
                ComicWipeReveal(startsCovered: false, covered: { land(target) },
                                done: { if wipeTarget == target { wipeTarget = nil } })
                    .id(wipes)
            }
        }
        .overlay {
            if arriving { ComicWipeReveal(startsCovered: true, done: { arriving = false }) }
        }
        .overlay {
            if shieldOffer {
                let status = training.shieldStatus
                ShieldOfferView(coachID: profiles.first?.coachID ?? "mack", three: status.raise3, week: status.raise7,
                                raise: raiseShield, notNow: declineShield)
                    .transition(.opacity)
            }
        }
        .alert("Couldn't save the reward.", isPresented: $problem) {
            Button("Try again") { if page == .loading { begin() } else { openNext() } }
            Button("Close") {
                if page == .loading { dismiss() } else {
                    queue = []
                    stars = []
                    page = result == nil ? .shelf : .loot
                }
            }
        } message: { Text("Your saved cards are safe.") }
    }

    /// Moves to another step behind the panel wipe. TASK-031: the wipe itself is silent; the key that asked for it
    /// clicks (the steps' next keys are big keys), and a key that opens a pack or a star-up is `.none` (its rip or
    /// star-up is its sound). A second request while one runs lands at once.
    private func go(_ next: Page, apply: (() -> Void)? = nil) {
        if let running = wipeTarget { land(running) }
        wipeApply = apply
        wipes += 1
        wipeTarget = next
    }

    private func land(_ target: Page) {
        wipeApply?()
        wipeApply = nil
        page = target
    }

    private func begin() {
        do {
            switch route {
            case .workout(let id):
                let settled = try store.settle(workoutID: id)
                result = settled
                recordFinish(settled)
                previews = settled.packs
                page = .workout
                shieldOffer = settled.score.workout.unwellExit && training.shieldStatus.offerAfterUnwell
            case .waiting:
                try store.refresh()
                previews = store.waitingPacks
                page = available.isEmpty ? .done : .shelf
            case .starter:
                previews = try store.grantStarterGift(focus: Self.starterTraits(from: profiles.first?.focusAreas ?? []))
                page = available.isEmpty ? .done : .shelf
            }
        } catch { problem = true }
    }

    static func starterTraits(from areas: [String]) -> [CardEngine.Trait] {
        let chosen = Set(areas.compactMap { area -> CardEngine.Trait? in
            switch area.lowercased() {
            case "legs", "glutes": .leg
            case "shoulders", "chest", "back", "arms": .upper
            case "cardio": .cardio
            default: nil
            }
        })
        return CardEngine.Trait.allCases.filter(chosen.contains)
    }

    private func recordFinish(_ result: CardWorkoutResult) {
        if let profile = profiles.first {
            let workout = result.score.workout
            let id = result.workoutID
            var lookup = FetchDescriptor<BarkbellData.WorkoutSession>(predicate: #Predicate { $0.id == id })
            lookup.fetchLimit = 1
            let found = (try? context.fetch(lookup))?.first
            let outcome = found?.outcome
            // TASK-027: paused time is not part of the workout's length.
            let paused = found.map { TrainingStore.pausedSeconds($0, in: context) } ?? 0
            let minutes = max(0, (workout.end.timeIntervalSince(workout.start) - paused) / 60)
            let event: CoachEvent
            if workout.unwellExit {
                event = .unwellExit
            } else if outcome == "automatic" || outcome == "autoSaved" {
                event = .forgottenWorkoutSaved
            } else {
                event = .workoutFinished(effectiveMinutes: minutes, substantialIdle: false)
            }
            finishMoment = coachSession.prepareFinish(event, profile: profile, workout: result.workoutID)
        }
    }

    private func startQueue(_ selected: [CardPackPreview]) {
        queue = selected.map(\.id)
        queueCount = queue.count
        openNext()
    }

    private func openNext() {
        guard let id = queue.first else {
            go(available.isEmpty ? .done : (result == nil ? .shelf : .loot))
            return
        }
        do {
            // open() saves all three copies, foil flags and star crossings atomically before any tear or flip.
            let committed = try store.open(packID: id)
            // A foil pulled in a workout's result is one of the rating request's good moments (`ReviewPrompt`).
            if case .workout = route, committed.cards.contains(where: \.copy.foil) { review?.noteFoil() }
            queue.removeFirst()
            go(.pack) {
                receipt = committed
                stars = committed.cards.filter(\.starUp)
                packLineUsed = false
                lastLine = nil
            }
        } catch { problem = true }
    }

    private func coachForCard(_ index: Int) {
        guard !packLineUsed, let cards = receipt?.cards, cards.indices.contains(index),
              let profile = profiles.first else { return }
        // The director receives one pack event. Wait for the highlighted card to turn before naming its rarity.
        let legendary = cards.firstIndex { store.catalog[$0.copy.id]?.rarity == .legendary }
        let duplicate = cards.firstIndex { $0.beforeCopies > 0 }
        guard index == (legendary ?? duplicate ?? 0) else { return }
        let event: CoachEvent = legendary != nil ? .packOpened(.legendary)
            : duplicate != nil ? .packOpened(.duplicate) : .packOpened(.ordinary)
        packLineUsed = true
        lastLine = coachSession.reward(event, profile: profile)
    }

    private func completePack() {
        if stars.isEmpty { openNext() } else { showStar() }
    }

    private func showStar() {
        if stars.first?.star == .three { courtesy?.noteThreeStar() }
        // TASK-021: "charge, then burst": the charge under the three copies flying in, the burst as they collide
        // (430 ms in). Played before the coach's star-up line, which waits for it.
        effects.cue(.starUp)
        let line = profiles.first.map { coachSession.reward(.cardStarredUp, profile: $0) }
        go(.star) { if let line { lastLine = line } }
    }

    private func finishStar() {
        if !stars.isEmpty { stars.removeFirst() }
        if stars.isEmpty { openNext() } else { showStar() }
    }

    private func finish() { onCards() }

    /// "3 days" / "A week": raise the shield (the store clips it to the month's allowance), then tell the coach.
    private func raiseShield(_ days: Int) {
        do {
            try training.raiseShield(days: days)
            effects.cue(.shieldOn)
            coachSession.send(.shieldChanged(true))
        } catch {
            // A refusal (allowance spent meanwhile) leaves nothing to raise: the offer simply goes away.
        }
        shieldOffer = false
    }

    /// "Not now": the offer is not made again today.
    private func declineShield() {
        try? training.dismissShieldOffer()
        shieldOffer = false
    }
}
