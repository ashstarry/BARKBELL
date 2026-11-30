// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import CardEngine
import DesignSystem
import SwiftUI

/// DEBUG screen fixtures for the one-pack-per-workout rule (docs/06 §5.3 v1.1), drawn by the real result and pack
/// screens (ShellRoot routes `packs.<state>` here; DEBUG only):
///
///   packs.lootPair     loot beat: today's workout pack with 2 cards + a gold record pack
///   packs.lootSingle   loot beat: a 1-card workout pack alone
///   packs.lootNone     loot beat with no pack: the reason line (TASK-036; `-ui-no-pack <reason>`, default notEligible)
///   packs.open1 / open2 / open3   pack opening of a 1-, 2- and 3-card workout pack, the printed card turned
///   packs.starterShelf   onboarding's three starter packs on the shelf (the first one wobbles; with
///                        `-ui-fixture-reduce-motion` its glow pulses instead)
///   packs.guideD / guideA / guideAKey / guideB / guideC / guideOff   b26 "HERE'S THE PLAN." after the starter packs:
///                        D no watch (notifications off, Thursday), A watch paired without the app (its sticker
///                        wobbles; AKey frozen at the wobble's peak), B watch app installed, C A with the "When do I
///                        call?" paper open, Off A with notifications off
///
/// SEAM: packs, reveals and the coach lines are fixture data; names and art come from the app's card catalogue.
struct PacksFixture: View {
    enum State: String, CaseIterable {
        case lootPair, lootSingle, lootNone, open1, open2, open3, starterShelf
        case guideD, guideA, guideAKey, guideB, guideC, guideOff
    }
    let state: State
    @Environment(CardStore.self) private var store
    @Environment(\.locale) private var locale
    private var spanish: Bool { locale.language.languageCode?.identifier == "es" }

    var body: some View {
        ZStack {
            BBColor.background.ignoresSafeArea()
            content
        }
        // The reward flow draws its close key over every page but the starter guide; show it here too.
        .overlay(alignment: .topTrailing) { if !state.rawValue.hasPrefix("guide") { ResultCloseKey {} } }
        .foregroundStyle(BBColor.text)
        .bbEffectsReduceMotion(ProcessInfo.processInfo.arguments.contains("-ui-fixture-reduce-motion"))
        .accessibilityIdentifier("fixture.packs." + state.rawValue)
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .guideD, .guideA, .guideAKey, .guideB, .guideC, .guideOff:
            StarterGuideFixture(state: state)
        case .lootPair:
            RewardLootView(packs: [Self.pack(1, .standard, .workout, "041", cards: 2), Self.pack(2, .gold, .record, "002", cards: 3)],
                           catalog: store.catalog,
                           coach: spanish ? "Dos cartas y un récord. Mañana quiero la tercera."
                                          : "Two cards and a record. Tomorrow I want the third.",
                           openOne: { _ in }, openAll: {}, finish: {}, animate: false)
        case .lootSingle:
            RewardLootView(packs: [Self.pack(1, .standard, .workout, "017", cards: 1)], catalog: store.catalog,
                           coach: spanish ? "Una carta. Las otras dos se ganan terminando."
                                          : "One card. The other two come from finishing.",
                           openOne: { _ in }, openAll: {}, finish: {}, animate: false)
        case .lootNone:
            RewardLootView(packs: [], catalog: store.catalog,
                           coach: spanish ? "¿Eso fue un entreno o un calentamiento? La bolsa está vacía."
                                          : "Was that a workout or a warm-up? The bag's empty.",
                           openOne: { _ in }, openAll: {}, finish: {}, animate: false, noPack: Self.noPack)
        case .open1:
            opening(Self.reveal(.standard, ["028"]))
        case .open2:
            opening(Self.reveal(.standard, ["009", "041"]))
        case .open3:
            opening(Self.reveal(.standard, ["017", "045", "053"], foil: "045"))
        case .starterShelf:
            RewardShelf(packs: [Self.pack(1, .standard, .extra, "041", cards: 3), Self.pack(2, .standard, .extra, "028", cards: 3),
                                Self.pack(3, .standard, .extra, "009", cards: 3)],
                        catalog: store.catalog, starter: true, openOne: { _ in }, openAll: {}, finish: {})
        }
    }

    /// b26: the mockup's content (Roxie, the three starter cards, "Leg day"), the page's own state for the time paper.
    private struct StarterGuideFixture: View {
        let state: State
        @Environment(\.locale) private var locale
        @State private var minute = 1050
        @State private var sheet: Bool
        init(state: State) { self.state = state; _sheet = SwiftUI.State(initialValue: state == .guideC) }
        var body: some View {
            let copy = TrainingCopy(locale: locale)
            let model = StarterGuideModel(
                binder: 9,
                cards: ["card_041_empty_bar_rookie", "card_028_zone_2_cruiser", "card_009_glute_valkyrie"]
                    .map { .init(image: Image($0), tier: .bronze) },
                session: .init(when: state == .guideD ? TodayRule.weekdayName(Self.thursday, calendar: .current, locale: locale)
                                   .sentenceCased(locale) : copy.text("guide.when.tomorrow"),
                               title: copy.spanish ? copy.text("Legs") : "Leg day",
                               dose: copy.text("guide.session.dose.other", "3", "35"),
                               moves: [.init(image: Image("ex_barbell_squat"), cardio: false),
                                       .init(image: Image("ex_barbell_hip_thrust"), cardio: false),
                                       .init(image: Image("ex_walking_on_incline_treadmill"), cardio: true)]),
                coachID: "roxie")
            StarterGuidePage(model: model,
                             watch: state == .guideD ? .none : state == .guideB ? .installed : .available,
                             notifications: state != .guideD && state != .guideOff, minute: minute,
                             keyframe: state == .guideAKey,
                             stillMotion: ProcessInfo.processInfo.arguments.contains("-ui-fixture-reduce-motion"),
                             editTime: { sheet = true }, allow: {}, done: {})
                .loggerPaperSheet(isPresented: sheet, onDismiss: { sheet = false }) {
                    ReminderTimeSheet(minute: minute, pick: { minute = $0 }, close: { sheet = false })
                }
        }
        /// A Thursday (2026-12-03), for D's "THURSDAY".
        static let thursday = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12))!
    }

    private func opening(_ reveal: CardPackReveal) -> some View {
        PackOpeningView(reveal: reveal, catalog: store.catalog, index: 1, total: 1, line: nil, another: false,
                        onReveal: { _ in }, next: {}, initialTurned: 1, frozen: CardsFixture.frozen ?? BBFXTime.settled,
                        animate: false)
    }

    /// `-ui-no-pack <reason>` picks the rule `packs.lootNone` names (default: not enough sets).
    static var noPack: NoPackReason {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-ui-no-pack"), args.indices.contains(i + 1),
              let reason = NoPackReason(rawValue: args[i + 1]) else { return .notEligible }
        return reason
    }

    static func pack(_ n: Int, _ type: PackType, _ reason: PackReason, _ first: String, cards: Int) -> CardPackPreview {
        CardPackPreview(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!, workoutID: nil,
                        type: type, reason: reason, firstCard: CardCopy(id: first), opened: false, cardCount: cards)
    }

    /// A workout pack holding exactly `ids`; the first is the card printed on the wrapper.
    static func reveal(_ type: PackType, _ ids: [String], foil: String? = nil) -> CardPackReveal {
        CardPackReveal(
            pack: pack(10, type, .workout, ids[0], cards: ids.count),
            cards: ids.enumerated().map { i, id in
                CardRevealItem(copy: CardCopy(id: id, foil: id == foil), beforeCopies: i, afterCopies: i + 1,
                               previousStar: i == 0 ? nil : .one, star: .one)
            })
    }
}
#endif
