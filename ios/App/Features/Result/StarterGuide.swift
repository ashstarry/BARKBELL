// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import DesignSystem
import SwiftData
import SwiftUI
import UserNotifications

// b26 "HERE'S THE PLAN." (`prototypes-and-scripts/v2/b26_starter_guide_real.html`, docs/02 §5 "b26 定稿方向"): the page
// that ends the STARTER reward route after the three starter packs. One fixed layout in every state (the no-watch
// screen is the base): the deck panel, the first session, the "I call you" panel, the coach panel (the only part whose
// content changes with the watch) and SEE YOU AT THE GYM. Positions are the mockup's CSS values (1 px = 1 pt) measured
// from the safe-area top; the coach panel takes the height that is left above the button.

/// What the page shows, already resolved: built from the stores by `StarterGuideView`, from the mockup by the fixture.
struct StarterGuideModel {
    struct Card {
        let image: Image
        let tier: BBCardTier
    }
    struct Move {
        let image: Image
        let cardio: Bool
    }
    struct Session {
        /// "Today", "Tomorrow" or the weekday ("Thursday"), sentence case (the meta letters it in capitals).
        let when: String
        let title: String
        /// "3 moves · about 35 min".
        let dose: String
        /// The first three moves of the day in order, the cardio finisher last when it is among them.
        let moves: [Move]
    }
    /// Cards in the binder ("✓ 9 CARDS IN THE BINDER").
    let binder: Int
    /// The auto-equipped starter deck, slot order.
    let cards: [Card]
    let session: Session?
    let coachID: String
}

/// The live page on the starter route: reads the deck, the next planned session, the notification permission, the
/// reminder time and the watch, and lets the time be picked here (the same paper as Settings › Reminders).
struct StarterGuideView: View {
    let finish: () -> Void
    @Environment(CardStore.self) private var store
    @Environment(TrainingStore.self) private var training
    @Environment(WorkoutSystemServices.self) private var services: WorkoutSystemServices?
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var phase
    @Query private var profiles: [UserProfile]
    @State private var permission: RemindersPanel.Permission?
    @State private var minute = 1050
    @State private var sheet = false
    private var copy: TrainingCopy { .init(locale: locale) }

    var body: some View {
        StarterGuidePage(model: model, watch: WatchPresence.current.state, notifications: permission != .denied && permission != .notAsked,
                         minute: minute, editTime: { sheet = true }, allow: allow, done: finish)
            .loggerPaperSheet(isPresented: sheet, onDismiss: { sheet = false }) {
                ReminderTimeSheet(minute: minute, pick: pick, close: { sheet = false })
            }
            .task { await readSystem() }
            // Back from iOS Settings (or the permission alert): read again.
            .onChange(of: phase) { _, now in if now == .active { Task { await readSystem() } } }
    }

    private func readSystem() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        permission = switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
        if let time = services?.reminderTime() { minute = time.minute }
    }

    private func pick(_ picked: Int) {
        minute = picked
        services?.chosenReminderMinute = picked
    }

    /// Settings › Reminders' action: ask when iOS never asked, else open this app's notification settings.
    private func allow() {
        if permission == .notAsked {
            Task { @MainActor in
                await RestNotifications.requestPermission()
                await readSystem()
                // Plan the nudges now that they may be delivered.
                if let services { services.notificationsEnabled = services.notificationsEnabled }
            }
        } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private var model: StarterGuideModel {
        let profile = profiles.first
        let cards = store.deck.cards.map { equipped in
            StarterGuideModel.Card(image: Image(Int(equipped.card.id).flatMap(CardArtwork.name(for:)) ?? "card_back"),
                                   tier: Optional(equipped.star).cardTier)
        }
        return StarterGuideModel(binder: store.collection.binderCopies, cards: cards,
                                 session: training.nextWorkout.map { session($0, profile: profile) },
                                 coachID: profile?.coachID ?? "mack")
    }

    private func session(_ day: TrainingDay, profile: UserProfile?) -> StarterGuideModel.Session {
        let calendar = Calendar.current, now = AppClock.now()
        let when: String
        if calendar.isDate(day.date, inSameDayAs: now) { when = copy.text("plan.today") }
        else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(day.date, inSameDayAs: tomorrow) {
            when = copy.text("guide.when.tomorrow")
        } else {
            when = TodayRule.weekdayName(day.date, calendar: calendar, locale: locale).sentenceCased(locale)
        }
        var moves = day.exercises.map { StarterGuideModel.Move(image: TrainingArt.exercise($0.id), cardio: false) }
        if day.cardioMinutes > 0 {
            let machine = profile.map { training.suggestedMachine($0, moves: day.exercises) } ?? ""
            moves.append(.init(image: TrainingArt.exercise(CardioWorkbenchView.artID(machine) ?? "3666"), cardio: true))
        }
        let count = DaySummary.moves(exercises: day.exercises.count, cardioMinutes: day.cardioMinutes)
        let minutes = DaySummary.minutes(sets: day.exercises.reduce(0) { $0 + $1.sets }, cardioMinutes: day.cardioMinutes)
        return .init(when: when, title: copy.plan(day.name),
                     dose: copy.text(count == 1 ? "guide.session.dose.one" : "guide.session.dose.other", String(count), String(minutes)),
                     moves: Array(moves.prefix(3)))
    }
}

/// The page itself (no stores): the layout of `b26_starter_guide_real.html` `phone()`.
struct StarterGuidePage: View {
    enum Watch { case none, waiting, ready }
    let model: StarterGuideModel
    let watch: WatchPresence.State
    /// iOS lets BARKBELL notify: RIIING! and the time key; otherwise RIIING? and Allow notifications.
    let notifications: Bool
    let minute: Int
    /// Fixtures: the waiting sticker frozen at its wobble's peak (the mockup's keyframe), or no wobble at all.
    var keyframe = false
    var stillMotion = false
    let editTime: () -> Void
    let allow: () -> Void
    let done: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var copy: TrainingCopy { .init(locale: locale) }

    private var sticker: Watch {
        switch watch {
        case .none: .none
        case .available: .waiting
        case .installed, .connected, .following: .ready
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let W = proxy.size.width + insets.leading + insets.trailing
            let H = proxy.size.height + insets.top + insets.bottom
            let layout = Layout(width: W, height: H, top: insets.top, bottom: insets.bottom)
            ZStack(alignment: .topLeading) {
                BBColor.background
                ScrollView {
                    canvas(layout).frame(width: W, height: layout.canvas, alignment: .topLeading)
                }
                .scrollDisabled(!layout.scrolls)
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: H - layout.footer)
                footer(layout)
            }
            .frame(width: W, height: H, alignment: .topLeading)
            .ignoresSafeArea()
        }
        .foregroundStyle(BBColor.text)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide.page")
    }

    // MARK: geometry

    /// The mockup's blocks: content top = safe top + 34 (heading row) + 14 + 57.2 (one Anton 38 line) + 14; panel 1 is
    /// 132 tall, panels 2 and 3 196 (12 apart), the coach panel fills the rest down to 10 pt above the footer (the
    /// button's 9 + 60 + 9 band over the bottom safe area). Below `minCoach` the page scrolls instead of squeezing.
    struct Layout {
        let width, height, top, bottom: CGFloat
        static let minCoach: CGFloat = 176
        var inner: CGFloat { width - 32 }
        var split: CGFloat { (inner * 0.555).rounded() }
        var c0: CGFloat { top + 119.2 }
        var p2: CGFloat { c0 + 132 + 12 }
        var mod: CGFloat { p2 + 196 + 12 }
        var footer: CGFloat { bottom + 78 }
        var coach: CGFloat { max(Self.minCoach, height - footer - 10 - mod) }
        var canvas: CGFloat { mod + coach + 16 }
        var scrolls: Bool { mod + coach + 10 + footer > height + 0.5 }
    }

    @ViewBuilder private func canvas(_ l: Layout) -> some View {
        ZStack(alignment: .topLeading) {
            heading(l)
            deckPanel(l).offset(x: 16, y: l.c0)
            sessionPanel(l).offset(x: 16, y: l.p2)
            callPanel(l).offset(x: 16 + l.split + 12, y: l.p2)
            coachModule(l)
        }
    }

    private func footer(_ l: Layout) -> some View {
        Button(action: done) { Text(verbatim: copy.text("guide.go")) }
            .buttonStyle(BBActionButtonStyle())
            .accessibilityIdentifier("reward.done")
            .padding(.horizontal, 16).padding(.top, 9)
            .frame(width: l.width, height: l.footer, alignment: .top)
            .background(BBColor.background)
            .offset(y: l.height - l.footer)
    }

    // MARK: heading

    private func heading(_ l: Layout) -> some View {
        ZStack(alignment: .topLeading) {
            GuideTag(text: copy.text("guide.tag", String(model.binder)), fill: BBColor.lime, check: true)
                .offset(x: 25, y: l.top + 9)
            (Text(verbatim: copy.text("guide.title.lead") + " ")
                + Text(verbatim: copy.text("guide.title.accent")).foregroundColor(BBColor.lime))
                .font(BBFont.face(.anton, 38, relativeTo: .largeTitle)).textCase(.uppercase)
                .foregroundStyle(BBColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: l.inner, alignment: .leading)
                .offset(x: 16, y: l.top + 48)
                .accessibilityAddTraits(.isHeader)
        }
    }

    // MARK: 1 · deck's loaded

    private func deckPanel(_ l: Layout) -> some View {
        let w = l.inner, h: CGFloat = 132, card = CGSize(width: 62, height: 91)
        let xs: [CGFloat] = [12, 12 + card.width * 0.66, 12 + card.width * 1.32], rot: [Double] = [-7, 1, 8], dy: [CGFloat] = [4, 0, 4]
        return GuidePanel(width: w, height: h) {
            ZStack { Color(bbRGB: 0x12160A); BBDots(origin: 1.5, color: BBColor.lime.opacity(0.13)) }
        } inner: {
            // z-order: the middle card on top, then the right one, then the left.
            ForEach([0, 2, 1].filter { $0 < model.cards.count }, id: \.self) { i in
                BBCardFrame(model.cards[i].tier) { model.cards[i].image.resizable().scaledToFill() }
                    .frame(width: card.width, height: card.height)
                    .rotationEffect(.degrees(rot[i]))
                    .offset(x: xs[i], y: 26 + dy[i])
            }
        } over: {
            GuideTag(text: copy.text("guide.deck.tag"), fill: BBColor.lime).offset(x: 9, y: 9)
            GuideNote(title: copy.text("guide.deck.note.title"), copy: copy.text("guide.deck.note"))
                .frame(width: 168)
                .offset(x: w - 14 - 168, y: (h / 2 - 42).rounded())
        }
        .rotationEffect(.degrees(-1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("guide.deck")
    }

    // MARK: 2 · first session

    private func sessionPanel(_ l: Layout) -> some View {
        let w = l.split, h: CGFloat = 196, g: CGFloat = 8, mt: CGFloat = 40
        let tile = ((w - 6 - 12 - 7 - 2 * g - 6) / 3).rounded(.down)
        let tileTop = ((mt + 72 + h - 6 - tile) / 2).rounded()
        return GuidePanel(width: w, height: h) {
            ZStack { BBColor.paper; BBDots(origin: 1.5) }
        } inner: {
            if let session = model.session {
                Text(verbatim: session.when.uppercased(with: locale))
                    .font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.14)
                    .foregroundStyle(BBColor.paperCaption).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: w - 6 - 18, alignment: .leading)
                    .offset(x: 12, y: mt)
                Text(verbatim: session.title.uppercased(with: locale))
                    .font(BBFont.face(.anton, 40, relativeTo: .largeTitle)).foregroundStyle(BBColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    // Anton's 60 pt line centred in the CSS 40 pt line box (a height proposal would shrink it).
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: w - 6 - 18, alignment: .leading)
                    .frame(height: 40)
                    .offset(x: 12, y: mt + 16)
                Text(verbatim: session.dose)
                    .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.paperCaption)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: w - 6 - 18, alignment: .leading)
                    .offset(x: 12, y: mt + 54)
                ForEach(Array(session.moves.enumerated()), id: \.offset) { i, move in
                    GuideMoveTile(number: i + 1, move: move)
                        .frame(width: tile, height: tile)
                        .offset(x: 12 + 7 + CGFloat(i) * (tile + g), y: tileTop)
                }
            } else {
                Text(verbatim: copy.text("guide.session.empty"))
                    .font(BBFont.face(.anton, 30, relativeTo: .title)).textCase(.uppercase).foregroundStyle(BBColor.ink)
                    .frame(width: w - 6 - 18, alignment: .leading)
                    .offset(x: 12, y: mt + 16)
            }
        } over: {
            GuideTag(text: copy.text("guide.session.tag"), fill: BBColor.lime).offset(x: 9, y: 9)
        }
        .rotationEffect(.degrees(0.8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("guide.session")
    }

    // MARK: 3 · I call you

    private func callPanel(_ l: Layout) -> some View {
        let w = l.width - 44 - l.split, h: CGFloat = 196, iw = w - 6
        let time = RemindersPanel.clock(minute, locale: locale)
        return GuidePanel(width: w, height: h) {
            ZStack { BBColor.card; BBDots(origin: 1.5, color: BBColor.text.opacity(0.06)) }
        } inner: {
            BBStrokedLettering(Text(verbatim: copy.text(notifications ? "guide.call.ring" : "guide.call.ring.off")), size: 30,
                               fill: notifications ? BBColor.yellow : BBSettingsInk.quiet, stroke: 4, drop: CGSize(width: 3, height: 3))
                .rotationEffect(.degrees(-9), anchor: .leading)
                .offset(x: 10, y: 46)
            if notifications {
                Button(action: editTime) { ReminderTimeKey(time: time) }
                    .buttonStyle(BBPressStyle()).bbKeySound(.small)
                    .frame(width: iw - 20)
                    .offset(x: 10, y: h - 96)
                    .accessibilityLabel(Text(verbatim: copy.text("settings.reminders.time.row") + ", " + time))
                    .accessibilityIdentifier("guide.time")
                Text(verbatim: copy.text("guide.call.days").uppercased(with: locale))
                    .font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.08)
                    .foregroundStyle(BBColor.steel).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: iw - 22, alignment: .leading)
                    .offset(x: 12, y: h - 34)
            } else {
                BBParagraph([BBRun(copy.text("guide.call.off"), .barlow(600), 15, color: BBSettingsInk.status)], lineHeight: 1.15,
                            relativeTo: .subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: iw - 22, alignment: .leading)
                    .offset(x: 12, y: 92)
                // `.btn.ghost` as Settings draws it (46, radius 12, 2 pt `#4A4B58`, Anton 16 .04em), its label shrunk
                // to one line as the mockup's fit does.
                Button(action: allow) {
                    // Tracked text ignores `minimumScaleFactor`: the largest size (down to 0.7) that fits one line.
                    ViewThatFits(in: .horizontal) {
                        ForEach([16, 15, 14, 13, 12, 11.2] as [CGFloat], id: \.self) { size in
                            Text(verbatim: copy.text("settings.reminders.ask").uppercased(with: locale))
                                .font(BBFont.face(.anton, size, relativeTo: .body)).tracking(size * 0.04)
                                .lineLimit(1).fixedSize()
                        }
                    }
                    .foregroundStyle(BBColor.text)
                    .padding(.horizontal, 12 + 2)
                        .frame(width: iw - 20, height: 46)
                        .bbBox(12, fill: .clear, border: BBColor.ghostLine, width: 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BBPressStyle())
                .offset(x: 10, y: h - 6 - 14 - 46)
                .accessibilityIdentifier("guide.allow")
            }
        } over: {
            GuideTag(text: copy.text("guide.call.tag"), fill: .white).offset(x: 9, y: 9)
        }
        .rotationEffect(.degrees(-1.4))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide.call")
    }

    // MARK: the coach panel

    @ViewBuilder private func coachModule(_ l: Layout) -> some View {
        let top = l.mod, h = l.coach, W = l.width
        let bottom = top + h - 3, innerL: CGFloat = 19, innerR = W - 19
        let coachW: CGFloat = 204, coachLeft = W - 16 - coachW + 8
        let pose = notifications ? "shout" : "smirk"
        GuidePanel(width: W - 32, height: h) {
            ZStack { Color(bbRGB: 0x8C9A58); BBDots(origin: 1.5, color: BBColor.ink.opacity(0.15)) }
        } inner: { EmptyView() } over: { EmptyView() }
            .offset(x: 16, y: top)
        // The bust: clipped at the panel's inner bottom and sides, free over its top edge; the waist runs 4 pt past
        // the inner bottom so the cut sits flush on the frame.
        TrainingArt.coach(model.coachID, pose).scaledToFit()
            .frame(width: coachW, height: coachW)
            .offset(x: coachLeft - innerL, y: bottom + 4 - coachW - (top - 40))
            .frame(width: innerR - innerL, height: bottom - top + 40, alignment: .topLeading)
            .clipped()
            .offset(x: innerL, y: top - 40)
            .accessibilityHidden(true)
        BBBalloonBox(fill: .white, radius: 18, border: 3, shadow: CGSize(width: 4, height: 5),
                     padding: EdgeInsets(top: 7, leading: 12, bottom: 8, trailing: 12),
                     tail: BBTailSpec(x: .right(-10), y: .middle, rotate: -45)) {
            Text(verbatim: balloonLine)
                .font(BBFont.face(.barlow(800, italic: true), 17, relativeTo: .body)).tracking(0.17).textCase(.uppercase)
                .foregroundStyle(BBColor.ink).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 170)
        .offset(x: 30, y: top + 18)
        .accessibilityIdentifier("guide.balloon")
        // The sticker's foot stays where the mockup's English one ends (≈ 16.5 pt above the panel's bottom), so a
        // longer line grows up towards the balloon, never out of the panel.
        stickerView
            .animation(.spring(duration: 0.45, bounce: 0.35), value: sticker)
            .frame(width: W - 30, height: top + h - 16.5, alignment: .bottomLeading)
            .offset(x: 30)
    }

    private var balloonLine: String {
        if notifications { return copy.text("guide.coach.on") }
        return copy.text("guide.coach.off", model.session?.when ?? copy.text("plan.today"))
    }

    @ViewBuilder private var stickerView: some View {
        switch sticker {
        case .none:
            HStack(spacing: 9) {
                WatchSymbol(solid: false, size: 24, color: BBColor.ink)
                BBParagraph([BBRun(copy.text("guide.watch.none"), .barlow(600), 15, color: BBColor.ink)], lineHeight: 1.15,
                            relativeTo: .subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 7 + 2).padding(.bottom, 8 + 2).padding(.leading, 10 + 2).padding(.trailing, 11 + 2)
            .frame(width: 236, alignment: .leading)
            .bbBox(0, fill: BBColor.paper, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 3))
            .rotationEffect(.degrees(-2))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("guide.watch.none")
        case .ready:
            GuideReadySticker(title: copy.text("guide.watch.ready.title"), line: copy.text("guide.watch.ready"))
                .rotationEffect(.degrees(-2))
                .padding(.bottom, -0.25)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("guide.watch.ready")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        case .waiting:
            GuideWaitingSticker(line: copy.text("guide.watch.waiting"), path: copy.text("guide.watch.path"),
                                animate: !reduceMotion && !stillMotion && !keyframe, keyframe: keyframe)
                .padding(.bottom, 0.25)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("guide.watch.waiting")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }
}

// MARK: - pieces

/// `.panel` + `.in`: radius 14, 3 pt ink, `0 6 0 #000` drop, the ground (fill and halftone) clipped to the box; the
/// inner layer is the padding box (inset 3, clipped, radius 11); `over` is drawn over the border, unclipped (tags,
/// the note).
private struct GuidePanel<Ground: View, Inner: View, Over: View>: View {
    let width: CGFloat
    let height: CGFloat
    @ViewBuilder let ground: () -> Ground
    @ViewBuilder let inner: () -> Inner
    @ViewBuilder let over: () -> Over
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .circular)
        ZStack(alignment: .topLeading) {
            shape.fill(Color.black).offset(y: 6)
            ground().frame(width: width, height: height).clipShape(shape)
            ZStack(alignment: .topLeading) { inner() }
                .frame(width: width - 6, height: height - 6, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .circular))
                .offset(x: 3, y: 3)
            shape.strokeBorder(BBColor.ink, lineWidth: 3)
            ZStack(alignment: .topLeading) { over() }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }
}

/// `.mini` as the guide uses it: Barlow 800 13, .06em, ink lettering on lime (or white), 2 pt ink, 2 2 black drop,
/// padding 1 6, −3° about its left edge; the heading's carries a 13 pt check (gap 4).
private struct GuideTag: View {
    let text: String
    let fill: Color
    var check = false
    var body: some View {
        HStack(spacing: 4) {
            if check { BBIcon(.check, size: 13, stroke: 3.4) }
            Text(verbatim: text).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.06)
                .textCase(.uppercase).lineLimit(1)
        }
        .foregroundStyle(BBColor.ink)
        .fixedSize()
        .padding(.vertical, 1 + 2).padding(.horizontal, 6 + 2)
        .bbBox(0, fill: fill, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 2), shadowColor: .black)
        .rotationEffect(.degrees(-3), anchor: .leading)
    }
}

/// `.todo` as the deck's note: yellow, 3 pt ink, 4 5 ink drop, padding 9 11 10 12, 3°, the paper tape across its top;
/// "IT WAITS ON HOME" (Barlow 800 15, .08em, capitals) over the line (Barlow 700 15 / 1.15) with the swap key inline
/// where the copy says `%@` (the move badge's box in lime: 20 pt, radius 6, 2 pt ink, −6°, 4 pt under the baseline).
private struct GuideNote: View {
    let title: String
    let copy: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: title.uppercased()).font(BBFont.face(.barlow(800), 15, relativeTo: .subheadline)).tracking(15 * 0.08)
                .lineLimit(1).minimumScaleFactor(0.7)
            GuideInlineKeyText(copy: copy, chip: Self.chip)
                .accessibilityLabel(Text(verbatim: copy.replacingOccurrences(of: "%@ ", with: "")))
        }
        .foregroundStyle(BBColor.ink)
        .padding(.top, 9 + 3).padding(.bottom, 10 + 3).padding(.leading, 12 + 3).padding(.trailing, 11 + 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ZStack { Rectangle().fill(BBColor.ink).offset(x: 4, y: 5); Rectangle().fill(BBColor.yellow) } }
        .overlay { Rectangle().strokeBorder(BBColor.ink, lineWidth: 3) }
        .overlay(alignment: .top) {
            Rectangle().fill(BBColor.paper.opacity(0.82))
                .overlay(alignment: .leading) { GuideDash().frame(width: 2) }
                .overlay(alignment: .trailing) { GuideDash().frame(width: 2) }
                .frame(width: 54, height: 15).rotationEffect(.degrees(-4)).offset(x: 2, y: -11 + 3)
                .allowsHitTesting(false)
        }
        .rotationEffect(.degrees(3))
    }

    /// The inline swap key, drawn once (1 pt margin each side, room for its −6° turn).
    @MainActor static let chip: UIImage? = {
        let key = ZStack {
            RoundedRectangle(cornerRadius: 6).fill(BBColor.lime)
            RoundedRectangle(cornerRadius: 6).strokeBorder(BBColor.ink, lineWidth: 2)
            BBIcon(.swap, size: 13, stroke: 2.8).foregroundStyle(BBColor.ink)
        }
        .frame(width: 20, height: 20)
        .rotationEffect(.degrees(-6))
        .frame(width: 24, height: 22)
        let renderer = ImageRenderer(content: key)
        renderer.scale = 3
        return renderer.uiImage
    }()
}

/// The note's line (Barlow 700 15 / 1.15) with the swap key set inline where the copy says `%@`, as Chrome sets an
/// inline box: the key's line grows below the baseline instead of pushing its own line down (a SwiftUI `Text` image
/// with a baseline offset grows the line above), so this is a label with a text attachment.
private struct GuideInlineKeyText: UIViewRepresentable {
    let copy: String
    let chip: UIImage?
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.isAccessibilityElement = false
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) { label.attributedText = text }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        let width = proposal.width ?? 200
        uiView.attributedText = text
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fit.height))
    }

    private var text: NSAttributedString {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let size = UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 15, compatibleWith: traits)
        let font = UIFont(name: BBFont.resolvedName(.barlow(700)), size: size) ?? .boldSystemFont(ofSize: size)
        let paragraph = NSMutableParagraphStyle()
        // CSS 1.15 against the face's own 1.2.
        paragraph.lineHeightMultiple = 1.15 / 1.2
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(BBColor.ink), .paragraphStyle: paragraph]
        let parts = copy.components(separatedBy: "%@")
        let out = NSMutableAttributedString(string: parts.first ?? copy, attributes: attributes)
        if parts.count > 1, let chip {
            let attachment = NSTextAttachment(image: chip)
            attachment.bounds = CGRect(x: 0, y: Self.chipDrop, width: chip.size.width, height: chip.size.height)
            let key = NSMutableAttributedString(attachment: attachment)
            key.addAttributes(attributes, range: NSRange(location: 0, length: key.length))
            out.append(key)
            out.append(NSAttributedString(string: parts.dropFirst().joined(separator: ""), attributes: attributes))
        }
        return out
    }

    /// Where the key's 22 pt canvas sits against the baseline (measured against the mockup's Chrome render).
    static let chipDrop: CGFloat = -7.5
}

/// A vertical `2px dashed rgba(0,0,0,.25)` edge.
private struct GuideDash: View {
    var body: some View {
        GeometryReader { box in
            Path { p in p.move(to: CGPoint(x: box.size.width / 2, y: 0)); p.addLine(to: CGPoint(x: box.size.width / 2, y: box.size.height)) }
                .stroke(Color.black.opacity(0.25), style: StrokeStyle(lineWidth: box.size.width, dash: [box.size.width * 3, box.size.width * 2]))
        }
    }
}

/// The session's move tile (`.mv`): radius 12, 2.5 pt ink (salmon for the cardio finisher), 3 4 black drop, paper
/// behind the art; the order number (Mono 800 12) in a 20 pt lime (salmon) badge, radius 6, 2 pt ink, −6°.
private struct GuideMoveTile: View {
    let number: Int
    let move: StarterGuideModel.Move
    var body: some View {
        let tint = move.cardio ? BBOnboard.Ink.salmon : BBColor.lime
        GeometryReader { box in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12).fill(Color.black).offset(x: 3, y: 4)
                RoundedRectangle(cornerRadius: 12).fill(BBColor.paper)
                move.image.resizable().scaledToFill()
                    .frame(width: box.size.width - 5, height: box.size.height - 5)
                    .clipShape(RoundedRectangle(cornerRadius: 9.5))
                    .offset(x: 2.5, y: 2.5)
                RoundedRectangle(cornerRadius: 12).strokeBorder(move.cardio ? tint : BBColor.ink, lineWidth: 2.5)
                Text(verbatim: String(number))
                    .font(BBFont.face(.mono(800), 12, relativeTo: .caption2)).foregroundStyle(BBColor.ink)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(RoundedRectangle(cornerRadius: 6).fill(tint))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(BBColor.ink, lineWidth: 2) }
                    .rotationEffect(.degrees(-6))
                    .offset(x: -4, y: -5)
            }
        }
        .accessibilityHidden(true)
    }
}

/// B: the watch app is on the wrist — an ink sticker, ALL SET (Anton 28, lime, .03em) over "Already on your wrist."
/// (Barlow 700 15, paper), the solid watch, and the lime check seal (60 pt, 3 pt ink, 3 4 drop, dashed inner ring, −7°)
/// stamped over its right end.
private struct GuideReadySticker: View {
    let title: String
    let line: String
    var body: some View {
        HStack(spacing: 10) {
            WatchSymbol(solid: true, size: 30, color: BBColor.lime)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).font(BBFont.face(.anton, 28, relativeTo: .title2)).tracking(28 * 0.03).textCase(.uppercase)
                    .foregroundStyle(BBColor.lime).frame(height: 28).fixedSize()
                Text(verbatim: line).font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.paper)
                    .fixedSize()
            }
        }
        .padding(.top, 9 + 3).padding(.bottom, 10 + 3).padding(.leading, 12 + 3).padding(.trailing, 40 + 3)
        .bbBox(0, fill: BBColor.ink, border: BBColor.ink, width: 3, shadow: CGSize(width: 4, height: 5))
        .overlay(alignment: .trailing) {
            ZStack {
                Circle().fill(BBColor.ink).offset(x: 3, y: 4)
                Circle().fill(BBColor.lime)
                Circle().strokeBorder(BBColor.ink, lineWidth: 3)
                Circle().strokeBorder(BBColor.ink.opacity(0.55), style: StrokeStyle(lineWidth: 2, dash: [6, 4])).padding(7)
                BBIcon(.check, size: 34, stroke: 4).foregroundStyle(BBColor.ink)
            }
            .frame(width: 60, height: 60)
            .rotationEffect(.degrees(-7))
            .offset(x: 27)
            .accessibilityHidden(true)
        }
    }
}

/// A: paired, the watch app not there yet — a white sticker with a strip of yellow/ink hazard tape along its top, the
/// watch on a small corner tag with a yellow "?", the two guesses and the install path. Every 4 s it wobbles once
/// (−2° → +2.5° → −2°, 0.6 s spring, pivoting near its left end) with two comic shake marks, and the "?" pops to 1.25×.
/// Reduce Motion: still, the "?" stays.
private struct GuideWaitingSticker: View {
    let line: String
    let path: String
    let animate: Bool
    let keyframe: Bool
    @State private var tick = 0

    var body: some View {
        let peak = keyframe ? 1.0 : 0.0
        VStack(alignment: .leading, spacing: 0) {
            BBParagraph([BBRun(line, .barlow(700), 15, color: BBColor.ink)], lineHeight: 1.15, relativeTo: .subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: path).font(BBFont.face(.barlow(800), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: 17.25)
        }
        .padding(.top, 15 + 3).padding(.bottom, 9 + 3).padding(.leading, 26 + 3).padding(.trailing, 8 + 3)
        .frame(width: 240, alignment: .leading)
        .bbBox(0, fill: .white, border: BBColor.ink, width: 3, shadow: CGSize(width: 4, height: 5))
        .overlay(alignment: .top) { GuideHazardTape().frame(height: 14) }
        .overlay(alignment: .topLeading) {
            WatchSymbol(solid: false, size: 28, color: BBColor.ink)
                .frame(width: 42, height: 42)
                .bbBox(10, fill: .white, border: BBColor.ink, width: 2.5, shadow: CGSize(width: 2, height: 3))
                .overlay(alignment: .topTrailing) {
                    Text(verbatim: "?").font(BBFont.face(.anton, 13, relativeTo: .caption)).foregroundStyle(BBColor.ink)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(BBColor.yellow))
                        .overlay { Circle().strokeBorder(BBColor.ink, lineWidth: 2) }
                        .background { Circle().fill(BBColor.ink).offset(x: 1.5, y: 1.5) }
                        .keyframeAnimator(initialValue: 1 + 0.25 * peak, trigger: tick) { view, scale in
                            view.scaleEffect(scale)
                        } keyframes: { _ in
                            if animate {
                                SpringKeyframe(1.25, duration: 0.25, spring: .snappy)
                                SpringKeyframe(1, duration: 0.35, spring: .bouncy)
                            } else { LinearKeyframe(1 + 0.25 * peak, duration: 0.01) }
                        }
                        .offset(x: 6.5, y: -6.5)
                }
                .rotationEffect(.degrees(-8))
                .offset(x: -18, y: -21)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .topLeading) { shakeMarks(left: true) }
        .overlay(alignment: .topTrailing) { shakeMarks(left: false) }
        .keyframeAnimator(initialValue: 4.5 * peak, trigger: tick) { view, angle in
            view.rotationEffect(.degrees(angle), anchor: UnitPoint(x: 0.12, y: 0.7))
        } keyframes: { _ in
            if animate {
                SpringKeyframe(4.5, duration: 0.25, spring: .snappy)
                SpringKeyframe(0, duration: 0.35, spring: .bouncy)
            } else { LinearKeyframe(4.5 * peak, duration: 0.01) }
        }
        .rotationEffect(.degrees(-2))
        .task(id: animate) {
            guard animate else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                if Task.isCancelled { break }
                tick += 1
            }
        }
    }

    /// `.wig`: two 14 × 3 ink dashes (−25°, the second 9 pt lower) beside each end, shown at the wobble's peak.
    private func shakeMarks(left: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(BBColor.ink).frame(width: 14, height: 3).rotationEffect(.degrees(-25))
            Capsule().fill(BBColor.ink).frame(width: 14, height: 3).rotationEffect(.degrees(-25)).offset(x: left ? 1 : -1)
        }
        .offset(x: left ? -17 : 19, y: left ? 21 : 5)
        .keyframeAnimator(initialValue: keyframe ? 1.0 : 0.0, trigger: tick) { view, opacity in
            view.opacity(opacity)
        } keyframes: { _ in
            if animate {
                LinearKeyframe(1, duration: 0.12)
                LinearKeyframe(1, duration: 0.2)
                LinearKeyframe(0, duration: 0.28)
            } else { LinearKeyframe(keyframe ? 1 : 0, duration: 0.01) }
        }
        .accessibilityHidden(true)
    }
}

/// The sticker's top strip: 3 pt ink sides and top, 2 pt ink bottom, the tier bar's −45° stripes (yellow 6, ink 6).
private struct GuideHazardTape: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(BBColor.ink))
            let band = CGRect(x: 3, y: 3, width: size.width - 6, height: size.height - 5)
            context.clip(to: Path(band))
            // Stripes run "/": each yellow band is a parallelogram 6 pt wide across the gradient line (12 pt period).
            let step = 12 * 2.squareRoot(), w = 6 * 2.squareRoot(), h = band.maxY
            var x = band.minX - h
            while x < band.maxX + h {
                var p = Path()
                p.move(to: CGPoint(x: x, y: h)); p.addLine(to: CGPoint(x: x + h, y: 0))
                p.addLine(to: CGPoint(x: x + h + w, y: 0)); p.addLine(to: CGPoint(x: x + w, y: h)); p.closeSubpath()
                context.fill(p, with: .color(BBColor.yellow))
                x += step
            }
        }
        .accessibilityHidden(true)
    }
}
