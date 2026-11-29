// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// Everything screen 05 (the Train home) shows, already formatted. `TrainScreen` builds it from the stores;
/// `HomeFixture` builds it from the mockup's content.
struct HomeModel {
    struct Move: Identifiable {
        let id: String
        let image: Image
        let name: String
        let dose: String
        /// The cardio finisher tile: not a link to an exercise page.
        let cardio: Bool
    }
    struct Day {
        /// "6 MOVES · ABOUT 50 MIN" (TASK-025: the whole day in one line), or "NEXT · 6 MOVES · …" on a rest day.
        let meta: String
        let title: String
        /// Every move of the day in order, the cardio finisher last.
        let moves: [Move]
    }
    struct Deck {
        let art: [Image]
        let name: String
        let chip: String
    }
    let coachID: String
    let coachName: String
    let mode: String
    let streak: Int
    /// A Rest Shield is up (the key is lit, the streak shows frozen).
    let shield: Bool
    let line: String
    let setupRemaining: Int
    let day: Day?
    let deck: Deck?
    let start: String
    /// TASK-031: START's key sound: `.none` when the press starts a fresh workout (its own bell, `.workoutStarted`),
    /// the big key's click when it resumes one or first asks (the Rest Shield, a short night).
    var startKey: BBKeySound = .none
    /// The same for "Just log cardio": `.none` when it starts fresh, else a small key.
    var cardioKey: BBKeySound = .none
    /// The coach bust's pose: `idle`, or `care` on a low-sleep day still waiting for its choice (`docs/05` §8.5).
    var pose = "idle"
    /// b20: the card after today's counted workout or on a planned rest day (nil: the plain card with START).
    var after: After?
    /// b20: a workout started today was cut short: the yellow sticky note on START (nil: none).
    var stickyNote: String?
    /// b20 part B: the lime strip under the coach's banner (a paired watch without BARKBELL on it). Where the home
    /// would not fit one screen with it, the coach's balloon carries it instead (`WatchInstallPrompt.stripFits`).
    var watchStrip = false
    /// The balloon's line may give way to the watch line (the greeting, a done or rest-day line); a short-night line
    /// or the coach's answer to "Not today" never does.
    var lineYields = true
    /// Fixtures: the balloon variant whatever the screen.
    var watchBalloonForced = false

    /// b20_home_done: the tag, "NEXT: THURSDAY", the plan's line, the ghost key and its small line.
    struct After {
        /// "TODAY'S DONE" carries a tick; "REST DAY" does not.
        let done: Bool
        let tag: String
        /// "NEXT: %@" already split round the value: the value is lime.
        let title: (lead: String, value: String, trail: String)
        /// "LEG DAY · 3 MOVES · ABOUT 35 MIN".
        let line: String
        let key: String
        let note: String
    }
}

/// Every user action of the home screen; the host owns sheets, navigation and the stores.
struct HomeActions {
    var settings: () -> Void = {}
    var preview: () -> Void = {}
    var detail: (String) -> Void = { _ in }
    var deck: () -> Void = {}
    var start: () -> Void = {}
    var quick: () -> Void = {}
    var cardio: () -> Void = {}
    var setup: () -> Void = {}
    /// The Rest Shield key: raise or lower the shield (`RestShieldMoment`).
    var shield: () -> Void = {}
    /// b20: the ghost key of a done or rest day ("Train again today", "Train anyway"): the paper that asks first.
    var again: () -> Void = {}
    /// b20 part B: the watch strip's HOW (the install paper, nothing counted, nothing started) and its "×".
    var watchHow: () -> Void = {}
    var watchDismiss: () -> Void = {}
}

/// b25: what each of the home's gaps can give up (points) when the page is a little taller than the screen.
enum HomeFit {
    static let stack: CGFloat = 4, coachTop: CGFloat = 9, foot: CGFloat = 7
    static let cardTop: CGFloat = 3, titleFoot: CGFloat = 5, deckTop: CGFloat = 7, keyTop: CGFloat = 5, cardFoot: CGFloat = 5
    static let afterTitleTop: CGFloat = 3, afterLineFoot: CGFloat = 5, afterNoteTop: CGFloat = 4, afterFoot: CGFloat = 4
}

/// Screen 05, laid out from `b1_training.html` (left phone), `b7_skip_cardio.html` (the setup sticker) and `v2.css`.
/// Element numbers refer to `ios/build/ui/05_home/INVENTORY.md`.
struct HomeSurface: View {
    let model: HomeModel
    let actions: HomeActions
    @Environment(\.locale) private var locale
    /// b20 part B: the scroll view's height, the content's height and the strip row's height, measured.
    @State private var viewport: CGFloat = 0
    @State private var content: CGFloat = 0
    /// The strip row's measured share (kept once measured) and whether it is in the layout now.
    @State private var stripRow: CGFloat = 0
    @State private var rowInLayout = false
    /// b25: how many points the page is taller than one screen at its drawn gaps (0: it fits). The page's own gaps
    /// give this much back, so a phone the home almost fits (iPhone 15 Pro; founder, 2026-11-29) shows it whole and
    /// has nothing to drag. Past what the gaps can spare (large text, a small phone) the page scrolls as before.
    @State private var squeeze: CGFloat = 0

    /// What each gap can spare, summed for the page as it is laid out now.
    private var spare: CGFloat {
        let outer = HomeFit.stack * (stripAsRow ? 3 : 2) + HomeFit.coachTop + HomeFit.foot
        guard model.day != nil else { return outer }
        let deck = model.deck == nil ? 0 : HomeFit.deckTop
        if model.after != nil {
            return outer + HomeFit.cardTop + HomeFit.afterTitleTop + HomeFit.afterLineFoot + deck + HomeFit.keyTop
                + HomeFit.afterNoteTop + HomeFit.afterFoot
        }
        return outer + HomeFit.cardTop + HomeFit.titleFoot + deck + (model.stickyNote == nil ? HomeFit.keyTop : 0) + HomeFit.cardFoot
    }
    /// 0 (drawn gaps) ... 1 (every gap at its tightest).
    private var fit: CGFloat { spare > 0 ? min(1, squeeze / spare) : 0 }
    /// A gap of `base` points that can give up `spare` of them.
    private func gap(_ base: CGFloat, _ spare: CGFloat) -> CGFloat { base - spare * fit }
    private func refit() {
        guard viewport > 0, content > 0 else { return }
        // The page at its drawn gaps: what is measured plus what the gaps gave back.
        let need = max(0, content + spare * fit - viewport)
        if abs(need - squeeze) > 0.5 { squeeze = need }
    }

    /// The strip as its own row, only where the home still fits one screen with it.
    private var stripAsRow: Bool {
        let row = stripRow > 0 ? stripRow : WatchInstallPrompt.rowHeight
        return model.watchStrip && !model.watchBalloonForced
            && WatchInstallPrompt.stripFits(contentWithoutRow: content - (rowInLayout ? row : 0), row: row, viewport: viewport)
    }
    /// Otherwise the coach's balloon carries it (when its line may give way).
    private var stripInBalloon: Bool { model.watchStrip && !stripAsRow && model.lineYields }

    private func copy(_ key: String, _ values: String...) -> String {
        let format = TrainingCopy(locale: locale).text(key)
        return values.isEmpty ? format : String(format: format, locale: locale, arguments: values)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: gap(9, HomeFit.stack)) {
                top
                coach.padding(.top, gap(14, HomeFit.coachTop))
                if stripAsRow {
                    WatchInstallStrip(how: actions.watchHow, dismiss: actions.watchDismiss).padding(.top, 2)
                        // The row's share of the content: its height plus the stack's 9 pt gap.
                        .onGeometryChange(for: CGFloat.self) { $0.size.height + 9 } action: { stripRow = $0 }
                        .onAppear { rowInLayout = true }
                        .onDisappear { rowInLayout = false }
                }
                if let day = model.day { today(day) } else { empty }
            }
            .frame(maxWidth: 650)
            // The links row below (outside the scroll) keeps the TRAIN key's bump clear now.
            .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, gap(10, HomeFit.foot))
            .frame(maxWidth: .infinity)
            // b20 part B: the whole scrolled content, measured against the scroll view's height.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { content = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
        .onChange(of: content) { _, _ in refit() }
        .onChange(of: viewport) { _, _ in refit() }
        .onChange(of: spare) { _, _ in refit() }
        // TASK-025: the two links sit left and right of the TRAIN key's bump, never under it.
        .safeAreaInset(edge: .bottom, spacing: 0) { alt }
        .foregroundStyle(BBColor.text)
    }

    // MARK: 1 · .top

    private var top: some View {
        HStack(spacing: 8) {
            Button(action: actions.settings) {
                HStack(spacing: 10) {
                    BBCoachFace(TrainingArt.coach(model.coachID, "avatar"))
                    BBWho(name: Text(verbatim: model.coachName), mode: Text(verbatim: model.mode))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(BBPressStyle())
            .accessibilityLabel(Text(verbatim: copy("Coach & settings")))
            .accessibilityIdentifier("coachSettings")
            Spacer(minLength: 0)
            LiveWatchMark()
            if model.streak > 0 {
                BBStreak(days: Text(verbatim: model.streak.formatted(.number.locale(locale))),
                         label: copy(model.streak == 1 ? "home.streak.one" : "home.streak.other"), frozen: model.shield)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: model.shield
                        ? copy("home.streak.frozen", model.streak.formatted(.number.locale(locale)))
                        : String(format: copy("%lld day streak"), locale: locale, model.streak)))
                    .accessibilityIdentifier("home.streak")
            }
            Button(action: actions.shield) {
                HomeKey(glyph: .shield, ink: model.shield ? BBShieldInk.glyph : BBColor.steel,
                        fill: model.shield ? BBShieldInk.fill : BBColor.card, edge: model.shield ? BBShieldInk.edge : BBColor.line)
            }
            .buttonStyle(BBPressStyle())
            // TASK-025: the key says what it is, in the header's small type, under it (outside the layout).
            .overlay(alignment: .top) { keyCaption("home.shield.caption", ink: model.shield ? BBShieldInk.glyph : BBColor.dim) }
            .accessibilityLabel(Text(verbatim: copy(model.shield ? "Shield active" : "Shield off")))
            .accessibilityHint(Text(verbatim: copy("Rest Shield")))
            .accessibilityIdentifier("home.shield")
            // TASK-025 item 8: Settings had only the avatar's tiny gear badge; now a real key, the last one.
            Button(action: actions.settings) {
                HomeKey(glyph: .gear, ink: BBColor.steel, fill: BBColor.card, edge: BBColor.line)
            }
            .buttonStyle(BBPressStyle())
            .overlay(alignment: .top) { keyCaption("home.settings.caption", ink: BBColor.dim) }
            .accessibilityLabel(Text(verbatim: copy("Settings")))
            .accessibilityIdentifier("home.settings")
        }
        .frame(minHeight: 46)
    }

    /// TASK-028 A2: the one-word caption centred under a header key. It gets the key's width plus half of the 8 pt
    /// gap on each side and shrinks to fit, so two captions never touch at any text size.
    private func keyCaption(_ key: String, ink: Color) -> some View {
        Text(verbatim: copy(key))
            .font(BBFont.face(.barlow(800), 10, relativeTo: .caption2)).tracking(10 * 0.1)
            .foregroundStyle(ink)
            .lineLimit(1).minimumScaleFactor(0.5)
            .frame(width: 48)
            .offset(y: 44)
            .accessibilityHidden(true)
    }

    // MARK: 2 · .coach

    private var coach: some View {
        BBCoachPanel(bust: TrainingArt.coach(model.coachID, model.pose)) {
            let parts = BBLettering.split(model.line)
            if stripInBalloon {
                BBBalloonBox(padding: EdgeInsets(top: 9, leading: 12, bottom: 10, trailing: 8), tail: .coachLeft) {
                    WatchInstallBalloon(how: actions.watchHow, dismiss: actions.watchDismiss)
                }
                .accessibilityIdentifier("home.coachLine")
            } else {
                BBBalloonBox(padding: EdgeInsets(top: 9, leading: 12, bottom: 10, trailing: 12), tail: .coachLeft) {
                    BBParagraph([
                        BBRun(parts.rest.isEmpty ? parts.lead : parts.lead + " ", .barlow(800, italic: true), 19,
                              color: BBColor.ink, tracking: 0.01, uppercase: true),
                        BBRun(parts.rest, .barlow(700), 19, color: BBColor.ink, tracking: 0.01),
                    ], lineHeight: 1.1, relativeTo: .body)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("home.coachLine")
            }
        } sticker: {
            if model.setupRemaining > 0 {
                Button(action: actions.setup) {
                    BBTodoSticker(Text(verbatim: copy("FINISH SETUP · %@ LEFT", String(model.setupRemaining))))
                }
                .buttonStyle(BBPressStyle())
                .accessibilityIdentifier("home.finishSetup")
            }
        }
    }

    // MARK: 3 · .darkcard.today

    @ViewBuilder private func today(_ day: HomeModel.Day) -> some View {
        if let after = model.after { done(day, after) } else { planned(day) }
    }

    private func planned(_ day: HomeModel.Day) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            BBTodayHead(meta: Text(verbatim: day.meta)) {
                Button(action: actions.preview) { BBLink(Text(verbatim: copy("View workout").uppercased(with: locale))) }
                    .buttonStyle(BBPressStyle())
                    .bbHitArea(width: 88, height: 17)
            }
            BBDayTitle(Text(verbatim: day.title)).padding(.top, 2).padding(.bottom, gap(10, HomeFit.titleFoot))
                .accessibilityAddTraits(.isHeader)
            MoveLane(moves: day.moves, open: actions.detail)
            if let deck = model.deck { deckRow(deck).padding(.top, gap(14, HomeFit.deckTop)) }
            startButton
                // b20: the sticky note's foot rests 9 pt into START's empty top band (the words and the arrow sit
                // lower, in the key's middle); the rest of it stands above the key, in room added for it.
                .overlay(alignment: .topTrailing) {
                    if let note = model.stickyNote {
                        HomeStickyNote(text: note)
                            .offset(x: 5, y: 9 - HomeStickyNote.height)
                    }
                }
                .padding(.top, model.stickyNote == nil ? gap(12, HomeFit.keyTop) : 28)
        }
        .padding(.horizontal, 13.5).padding(.top, gap(11.5, HomeFit.cardTop)).padding(.bottom, gap(14.5, HomeFit.cardFoot))
        .bbBox(16, fill: BBColor.card, border: BBColor.line, width: 1.5)
    }

    /// b20_home_done: the same card after today's workout (or on a rest day): the tag where the meta was, the next
    /// day as the title, the moves and the deck dimmed, the ghost key instead of START and one small line.
    private func done(_ day: HomeModel.Day, _ after: HomeModel.After) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                HomeDayTag(text: after.tag, tick: after.done)
                Spacer(minLength: 0)
                Button(action: actions.preview) { BBLink(Text(verbatim: copy("View workout").uppercased(with: locale))) }
                    .buttonStyle(BBPressStyle())
                    .bbHitArea(width: 88, height: 17)
            }
            BBDayTitle(Text(verbatim: after.title.lead) + Text(verbatim: after.title.value).foregroundColor(BBColor.lime)
                       + Text(verbatim: after.title.trail))
                .padding(.top, gap(6, HomeFit.afterTitleTop))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("home.next")
            Text(verbatim: after.line)
                .font(BBFont.face(.barlow(700), 13, relativeTo: .caption)).tracking(13 * 0.1).textCase(.uppercase)
                .foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.top, 4).padding(.bottom, gap(10, HomeFit.afterLineFoot))
            VStack(spacing: 0) {
                MoveLane(moves: day.moves, open: actions.detail)
                if let deck = model.deck { deckRow(deck).padding(.top, gap(14, HomeFit.deckTop)) }
            }
            .opacity(0.78)
            Button(action: actions.again) {
                HStack(spacing: 8) {
                    Text(verbatim: after.key).lineLimit(1).minimumScaleFactor(0.7)
                    BBIcon(.arrow, size: 17, stroke: 3)
                }
            }
            .buttonStyle(HomeGhostKeyStyle())
            .padding(.top, gap(12, HomeFit.keyTop))
            .accessibilityIdentifier("home.again")
            Text(verbatim: after.note)
                .font(BBFont.face(.barlow(600), 13, relativeTo: .caption)).tracking(13 * 0.04)
                .foregroundStyle(BBColor.dim.opacity(0.85))
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                .padding(.top, gap(8, HomeFit.afterNoteTop))
        }
        .padding(.horizontal, 13.5).padding(.top, gap(11.5, HomeFit.cardTop)).padding(.bottom, gap(12, HomeFit.afterFoot))
        .bbBox(16, fill: BBColor.card, border: BBColor.line, width: 1.5)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            BBDayTitle(Text(verbatim: copy("Your next workout")))
            Text(verbatim: copy("Your plan has no upcoming sessions.")).font(BBFont.face(.barlow(700), 16, relativeTo: .body))
                .foregroundStyle(BBColor.dim)
            if !model.start.isEmpty { startButton }
        }
        .padding(.horizontal, 13.5).padding(.top, 11.5).padding(.bottom, 14.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bbBox(16, fill: BBColor.card, border: BBColor.line, width: 1.5)
    }

    private func deckRow(_ deck: HomeModel.Deck) -> some View {
        Button(action: actions.deck) {
            BBDeckRow {
                BBCardFan(deck.art)
            } label: {
                // `small` sits in a 19 pt line box; `b` (18 / 1.15) follows 1 pt below.
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: copy("YOUR DECK")).font(BBFont.face(.barlow(400), 13, relativeTo: .caption))
                        .frame(height: 16).padding(.top, 3)
                    (Text(verbatim: deck.name + " ") + Text(verbatim: deck.chip).foregroundColor(BBColor.lime)
                     + Text(verbatim: deck.chip.hasPrefix("×") ? " " + copy("home.deck.today") : ""))
                        .font(BBFont.face(.barlow(700), 18, relativeTo: .headline))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            } link: {
                BBLink(Text(verbatim: copy("CHANGE")))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle())
        .accessibilityIdentifier("home.deck")
    }

    private var startButton: some View {
        Button(action: actions.start) {
            Text(verbatim: model.start).lineLimit(1).minimumScaleFactor(0.6)
        }
        .buttonStyle(BBActionButtonStyle()).bbKeySound(model.startKey)
        .accessibilityIdentifier("home.start")
    }

    // MARK: 4 · .alt

    /// The width kept free over the TRAIN key's bump (the tab bar's 92 pt centre column, its glow included).
    static let bumpClearance: CGFloat = 108

    /// TASK-025 (docs/02 §5.52): on the iPhone 15 Pro the TRAIN key covered the middle of one centred line. Now
    /// "Short on time? Quick build" stands left of the key and "Just log cardio" right of it, pinned just above the
    /// tab bar; each link is a full 44 pt target and nothing sits under the key.
    private var alt: some View {
        let link = { (text: String) in
            BBAltLinks<EmptyView, EmptyView>.link(Text(verbatim: text))
                .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).tracking(15 * 0.03)
        }
        return HStack(alignment: .bottom, spacing: 0) {
            Button(action: actions.quick) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: copy("Short on time?"))
                        .font(BBFont.face(.barlow(700), 12, relativeTo: .caption)).tracking(12 * 0.03)
                        .foregroundStyle(BBColor.dim)
                    link(copy("Quick build"))
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .bottomLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(BBPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.quick")
            Color.clear.frame(width: Self.bumpClearance, height: 1).accessibilityHidden(true)
            Button(action: actions.cardio) {
                link(copy("Just log cardio"))
                    .multilineTextAlignment(.trailing).lineLimit(2).minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .bottomTrailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BBPressStyle()).bbKeySound(model.cardioKey)
            .accessibilityIdentifier("home.cardio")
        }
        // TASK-028 A3: 10 pt of air between the links' underline and the tab bar's top line.
        .padding(.horizontal, 16).padding(.bottom, 11)
        .frame(maxWidth: 650).frame(maxWidth: .infinity)
        .background(BBColor.background)
    }
}

/// TASK-025 item 7: today's card shows every move of the day. Three or fewer stand in three equal columns (as
/// before); more run in a sideways lane (`BBLane`, TASK-028 A1) whose tiles are sized so the fourth is cut at the
/// card's inner margin, snapping to tiles, with the lane's chevron key on the pictures' middle. Each tile: its order
/// number, the picture, the name and the dose; the cardio finisher last, in salmon. A tap on an exercise opens its
/// page; the cardio tile is not a link. The first time the home shows on a calendar day the lane peeks once.
struct MoveLane: View {
    let moves: [HomeModel.Move]
    let open: (String) -> Void
    static let gap: CGFloat = 10
    /// The room above the tiles for the number badges (and below for the hard drops) inside the scroll view's clip.
    static let badgeRoom: CGFloat = 6
    @State private var width: CGFloat = 0
    /// The calendar day ("yyyy-MM-dd") the lane last peeked on.
    // DECISION: kept on this device only (not synced): a second device peeks once on its own first home of the day.
    @AppStorage("home.lane.peekDay") private var peekDay = ""

    /// Three whole tiles and half of the fourth across the card's inner width.
    static func tileWidth(lane: CGFloat) -> CGFloat { max(72, (lane - 3 * gap) / 3.5) }

    private var today: String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: AppClock.now())
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    var body: some View {
        if moves.count <= 3 {
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(Array(moves.enumerated()), id: \.element.id) { i, move in tile(move, i).frame(maxWidth: .infinity) }
                ForEach(0..<max(0, 3 - moves.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            }
        } else {
            let side = Self.tileWidth(lane: width)
            let day = today
            BBLane(surface: .dark, keyCenter: Self.badgeRoom + side / 2, snap: true, peek: peekDay != day,
                   didPeek: { peekDay = day }) {
                HStack(alignment: .top, spacing: Self.gap) {
                    ForEach(Array(moves.enumerated()), id: \.element.id) { i, move in
                        tile(move, i).frame(width: side).bbLaneItem(i)
                    }
                }
                .scrollTargetLayout()
                // Room for the number badges above and the hard shadows below (the scroll view clips).
                .padding(.top, Self.badgeRoom).padding(.bottom, 5)
            }
            .padding(.top, -Self.badgeRoom).padding(.bottom, -5)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .accessibilityIdentifier("home.lane")
        }
    }

    @ViewBuilder private func tile(_ move: HomeModel.Move, _ index: Int) -> some View {
        let face = NumberedMoveTile(number: index + 1, move: move)
        if move.cardio {
            face.accessibilityElement(children: .combine)
        } else {
            Button { open(move.id) } label: { face }
                .buttonStyle(BBPressStyle())
                .accessibilityIdentifier("home.exercise." + move.id)
        }
    }
}

/// `BBMoveTile` with the move's order number on the picture's corner; the cardio finisher's number and dose in salmon.
struct NumberedMoveTile: View {
    let number: Int
    let move: HomeModel.Move
    var body: some View {
        let tint = move.cardio ? BBOnboard.Ink.salmon : BBColor.lime
        VStack(spacing: 0) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    GeometryReader { box in
                        move.image.resizable().scaledToFill().frame(width: box.size.width - 5, height: box.size.height - 5)
                            .clipShape(RoundedRectangle(cornerRadius: 9.5))
                            .position(x: box.size.width / 2, y: box.size.height / 2)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12).fill(BBColor.paper))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(move.cardio ? tint : BBColor.ink, lineWidth: 2.5) }
                .background { RoundedRectangle(cornerRadius: 12).fill(Color.black).offset(x: 3, y: 4) }
                .overlay(alignment: .topLeading) {
                    Text(verbatim: String(number))
                        .font(BBFont.face(.mono(800), 12, relativeTo: .caption2)).foregroundStyle(BBColor.ink)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(RoundedRectangle(cornerRadius: 6).fill(tint))
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(BBColor.ink, lineWidth: 2) }
                        .rotationEffect(.degrees(-6))
                        .offset(x: -4, y: -5)
                        .accessibilityHidden(true)
                }
            BBParagraph([BBRun(move.name, .barlow(700), 16, color: BBColor.text)], lineHeight: 1.1, alignment: .center,
                        relativeTo: .callout, lines: 2)
                .padding(.top, 7)
            Text(verbatim: move.dose).font(BBFont.face(.mono(800), 13, relativeTo: .caption)).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.7).frame(height: 17).padding(.top, 3)
        }
    }
}

/// A header key (`BBShieldKey`'s family): the glyph in a 40 pt rounded box with a 2 pt edge. 40 wide, not 44, so the
/// avatar, the streak, the shield and the gear fit 393 pt in English and Spanish; the tap area stays 44 tall.
struct HomeKey: View {
    let glyph: BBHomeGlyph
    let ink: Color
    let fill: Color
    let edge: Color
    var body: some View {
        Group {
            if glyph == .gear { HomeGearGlyph().frame(width: 22, height: 22) } else { BBHomeIcon(glyph, size: 22) }
        }
            .foregroundStyle(ink)
            .frame(width: 40, height: 40)
            .bbBox(12, fill: fill, border: edge, width: 2)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
    }
}

/// The gear in the header icons' hand (24-unit grid, 2.4 pt round stroke): eight square teeth around a ring and a hole.
/// (`BBHomeIcon(.gear)` draws nothing.)
struct HomeGearGlyph: View {
    var body: some View {
        Canvas { context, canvas in
            let s = canvas.width / 24
            context.scaleBy(x: s, y: s)
            let style = StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
            let c = CGPoint(x: 12, y: 12)
            var outline = Path()
            let teeth = 8
            for i in 0..<(teeth * 4) {
                // Each tooth: up the flank, across the top, down the flank, across the root.
                let step = Double(i) / Double(teeth * 4) * 2 * .pi - .pi / Double(teeth * 2)
                let r: Double = (i % 4 == 1 || i % 4 == 2) ? 9.6 : 7.2
                let p = CGPoint(x: c.x + r * cos(step), y: c.y + r * sin(step))
                if i == 0 { outline.move(to: p) } else { outline.addLine(to: p) }
            }
            outline.closeSubpath()
            context.stroke(outline, with: .foreground, style: style)
            context.stroke(Path(ellipseIn: CGRect(x: 9, y: 9, width: 6, height: 6)), with: .foreground, style: style)
        }
        .accessibilityHidden(true)
    }
}
