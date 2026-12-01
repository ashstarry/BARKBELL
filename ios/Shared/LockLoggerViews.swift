// SPDX-License-Identifier: AGPL-3.0-only
import AppIntents
import SwiftUI
import WidgetKit

// The workout Live Activity's faces (TASK-016, `prototypes-and-scripts/v2/b10_lock_logger.html`). Compiled into the
// widget extension and the app, so the app's tests can render every state. Two lines, one glance:
// line 1 says what is going on (face, exercise or sticker, set count, today's pack), line 2 is for the thumb (keys at
// least 44 pt, the main key always on the right). Keys keep their size at every text size; labels shrink instead.

typealias LockState = BarkbellWorkoutAttributes.ContentState

enum LockInk {
    static let lime = WidgetInk.lime, ink = WidgetInk.ink, text = WidgetInk.text, dim = WidgetInk.dim
    static let red = WidgetInk.red, yellow = WidgetInk.yellow
    /// The island's lighter over-run red (`b3_cardio_overtime.html`).
    static let overRed = WidgetInk.rgb(0xFF5A4F)
    static let card = WidgetInk.rgb(0x15151B), line = WidgetInk.rgb(0x292934), key = WidgetInk.rgb(0x23232C)
    static let quiet = WidgetInk.rgb(0x4A4B58), quietText = WidgetInk.rgb(0xCFD0D8), off = WidgetInk.rgb(0x4A4B58)
    /// CHILL's over-run card under the yellow (the in-app rest bar, `b6_week_chill.html`).
    static let gentleCard = WidgetInk.rgb(0x1A1605)
    static let slot = WidgetInk.rgb(0x5A5B68)
    /// TASK-027 (`b11_clock_states.html`): the paper white of "this set", the red bar's card, the paused bar.
    static let paper = WidgetInk.rgb(0xF3EBD3)
    static let lateCard = WidgetInk.rgb(0x220707)
    static let pausedLine = WidgetInk.rgb(0x55566A), pausedTag = WidgetInk.rgb(0x3A3B48)
}

/// The clock time a dimmed (Always-On) clock counts to or from ("10:42 AM"), as plain words in the app's language.
/// The comic faces lack the narrow no-break space the formatter puts before AM / PM: it becomes a plain space.
enum LockClockTime {
    static func text(_ date: Date, language: String) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Locale(identifier: language)))
            .replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}

/// TASK-027: the colours of the clock's four looks (lime rest, paper set, yellow running late, red late).
enum ClockLook {
    static func accent(_ phase: WorkoutClockPhase) -> Color {
        switch phase {
        case .rest: LockInk.lime
        case .set: LockInk.paper
        case .runningLate: LockInk.yellow
        case .late: LockInk.red
        }
    }
    /// The card's outline: quiet grey while lifting (the calm look), the accent otherwise.
    static func frame(_ phase: WorkoutClockPhase) -> Color { phase == .set ? LockInk.quiet : accent(phase) }
    static func card(_ phase: WorkoutClockPhase) -> Color {
        switch phase {
        case .rest, .set: .black
        case .runningLate: LockInk.gentleCard
        case .late: LockInk.lateCard
        }
    }
    /// Ink on an accent slab (the GO key, the stickers).
    static func ink(_ phase: WorkoutClockPhase) -> Color { phase == .late ? .white : LockInk.ink }
}

/// The bundled faces. `scaled` labels follow the user's text size (clamped by the views); numbers and key words do not.
enum LockType {
    static func anton(_ size: CGFloat, scaled: Bool = false) -> Font {
        scaled ? .custom("Anton-Regular", size: size, relativeTo: .headline) : .custom("Anton-Regular", fixedSize: size)
    }
    static func barlow(_ size: CGFloat, scaled: Bool = false) -> Font {
        scaled ? .custom("BarlowCondensed-ExtraBold", size: size, relativeTo: .footnote)
            : .custom("BarlowCondensed-ExtraBold", fixedSize: size)
    }
    static func mono(_ size: CGFloat) -> Font { .custom("JetBrainsMonoRoman-ExtraBold", fixedSize: size) }
    static func bangers(_ size: CGFloat) -> Font { .custom("Bangers-Regular", fixedSize: size) }
}

/// Words of the surface, in the app's language.
struct LockWords {
    let language: String
    func callAsFunction(_ key: String, _ values: String...) -> String {
        SharedCopy.text(key, .lock, language: language, values: values)
    }
    func rest(_ key: String) -> String { SharedCopy.text(key, .rest, language: language) }
}

/// b34: the tags of supersets and drops (mock-up `b34_superset_dropset_v4` L1–L5), shared by the card and the island.
extension BarkbellWorkoutAttributes.ContentState {
    /// "SET 2 / 4", "WARM-UP 1 / 2", or a superset member's "A1 · SET 2 / 3".
    func setTag(_ words: LockWords) -> String {
        (superset.map { $0 + " · " } ?? "") + words(warmup ? "lock.warmup" : "lock.set") + " \(setIndex) / \(setTotal)"
    }
    /// The working card's tag: the set's, or the drop card's grey "DROP 1".
    func workTag(_ words: LockWords) -> String { drop.map { words("lock.drop.tag", $0) } ?? setTag(words) }
    /// The rest's own word: REST, ROUND REST (after a superset's round) or RESET (a risky pair's reset).
    func restWord(_ words: LockWords) -> String {
        switch restKind {
        case "round": words("lock.superset.roundRest")
        case "gap": words("lock.superset.reset")
        default: words.rest("rest.title.running")
        }
    }
}

// MARK: - Over-run (system-switched at the deadline)

extension EnvironmentValues {
    /// Only the current look, no system-switched looks: still-image renders (tests; the switch only works on a live
    /// surface) and the Dynamic Island (device report 2026-11-28: memory; it follows the app's updates instead).
    @Entry var lockStillImage = false
}

/// A system-rendered date gauge: black until the last quarter-second before `deadline`, then white (`until`: white,
/// then black). Used as a mask, it lets SpringBoard change something at the deadline with no update from the app.
///
/// Device report 2026-11-28 (the phone killed the widget extension for memory): no `GeometryReader`; the bar is
/// stretched far past any piece it masks and cut to the piece by `clipped()`.
struct LockDeadlineInk: View {
    let deadline: Date
    var until = false
    var body: some View {
        Color.black
            .overlay {
                ProgressView(timerInterval: deadline.addingTimeInterval(-0.25)...deadline, countsDown: false) {
                    EmptyView()
                } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear).tint(.white)
                .frame(height: 4)
                .padding(.horizontal, -6)
                .scaleEffect(x: 1, y: 400)
            }
            .clipped()
            .compositingGroup().contrast(12)
            .inverted(until)
            .luminanceToAlpha()
            .accessibilityHidden(true)
    }
}

private extension View {
    @ViewBuilder func inverted(_ on: Bool) -> some View {
        if on { colorInvert() } else { self }
    }
}

/// Shows a piece only from `from` (nil: now) until `until` (nil: for good), switched by the system: two plain black
/// layers, each shown by a deadline gauge, erase the piece before and after its time. The piece itself is never
/// masked. The erasers reach 8 pt past the piece's frame (outer rings, hard shadows, the leaning digits).
struct LockTimeWindow: ViewModifier {
    let from: Date?
    let until: Date?
    func body(content: Content) -> some View {
        content
            .overlay {
                ZStack {
                    if let from { Color.black.mask { LockDeadlineInk(deadline: from, until: true) }.blendMode(.destinationOut) }
                    if let until { Color.black.mask { LockDeadlineInk(deadline: until) }.blendMode(.destinationOut) }
                }
                .padding(-8)
                .allowsHitTesting(false)
            }
            .compositingGroup()
    }
}

/// TASK-027: draws a piece in the look of every part of the clock ladder that is still to come, and lets the system
/// switch looks at the rest's end (white), the set's end (yellow) and the change to red, with no update from the app.
/// The looks share one space (the largest look's), each placed by `alignment`.
///
/// Device report 2026-11-28 (the phone killed the widget extension for memory, 1920 pages = 30 MB): the extension
/// encodes every look of every piece, so looks are what the card costs. This used to add hidden copies of every look
/// to size the ladder and lay each later look over the earlier ones on a backing colour; now every look is drawn
/// once, in a plain `ZStack` that sizes to the largest, and shown only in its own time (`LockTimeWindow` erases it
/// before and after). Looks with equal `key`s are drawn once. Measured on the simulator (`WidgetMemoryTests`): the
/// biggest single cost was a live `.time` text inside the dimmed clock's looks (about 16 MB; now plain words,
/// `LockClockTime`), then the hidden copies, then the island repeating the card's switched looks (the island now
/// draws its current look only, `lockStillImage`).
struct ClockLadder<Content: View>: View {
    let rest: BarkbellWorkoutAttributes.Rest?
    /// Where a smaller look sits in the space of the largest one.
    var alignment: Alignment = .center
    /// Looks with equal keys draw the same thing: a later look equal to the one before it is left out (nil: every
    /// look differs).
    var key: ((WorkoutClockPhase) -> AnyHashable)? = nil
    /// Plain opaque colours only (the card's ground): later looks are simply laid over the earlier ones under the
    /// deadline mask (no eraser needed, nothing shows through).
    var cover = false
    @ViewBuilder let content: (WorkoutClockPhase) -> Content
    @Environment(\.lockStillImage) private var still

    var body: some View {
        if let rest {
            let now = Date()
            let current = rest.phase(at: now)
            let later = still ? [] : Self.looks(after: current, rest.switches.filter { $0.1 > now }, key: key)
            if later.isEmpty {
                content(current)
            } else if cover {
                ZStack(alignment: alignment) {
                    content(current)
                    ForEach(later.indices, id: \.self) { i in
                        content(later[i].0).mask { LockDeadlineInk(deadline: later[i].1) }.accessibilityHidden(true)
                    }
                }
            } else {
                let steps: [(WorkoutClockPhase, Date?)] = [(current, nil)] + later.map { ($0.0, Optional($0.1)) }
                ZStack(alignment: alignment) {
                    ForEach(steps.indices, id: \.self) { i in
                        content(steps[i].0)
                            .modifier(LockTimeWindow(from: steps[i].1, until: i + 1 < steps.count ? steps[i + 1].1 : nil))
                            .accessibilityHidden(i > 0)
                    }
                }
            }
        } else {
            content(.rest)
        }
    }

    /// The later looks worth drawing: each switch whose look differs from the one shown before it.
    static func looks(after current: WorkoutClockPhase, _ switches: [(WorkoutClockPhase, Date)],
                      key: ((WorkoutClockPhase) -> AnyHashable)?) -> [(WorkoutClockPhase, Date)] {
        guard let key else { return switches }
        var shown = key(current)
        var out: [(WorkoutClockPhase, Date)] = []
        for step in switches where key(step.0) != shown {
            out.append(step)
            shown = key(step.0)
        }
        return out
    }
}

/// TASK-030: the first set's clock passing zero: a small label that changes at `from` (`content(false)` until then,
/// `content(true)` after; nil: never), switched by the system. The digits themselves use `ClockDigits`.
struct ClockSign<Content: View>: View {
    let from: Date?
    var alignment: Alignment = .leading
    @ViewBuilder let content: (Bool) -> Content
    @Environment(\.lockStillImage) private var still

    var body: some View {
        if let from, !still, from > Date() {
            ZStack(alignment: alignment) {
                content(false).modifier(LockTimeWindow(from: nil, until: from))
                content(true).modifier(LockTimeWindow(from: from, until: nil)).accessibilityHidden(true)
            }
        } else {
            content(from.map { Date() >= $0 } ?? false)
        }
    }
}

/// The clock's digits with "+" in front from `plusFrom` on (nil: never; past: already). When the sign is still to
/// come, the system switches between the digits and "+" with the digits at that moment (`LockTimeWindow`; a timer
/// text takes the whole width, so the "+" cannot be placed beside it on its own).
struct ClockDigits: View {
    let target: Date
    let plusFrom: Date?
    var alignment: Alignment = .leading
    let style: (Text) -> Text
    @Environment(\.lockStillImage) private var still

    var body: some View {
        if let plusFrom, !still, plusFrom > Date() {
            ZStack(alignment: alignment) {
                style(Text(target, style: .timer)).modifier(LockTimeWindow(from: nil, until: plusFrom))
                style(Text(verbatim: "+") + Text(target, style: .timer)).modifier(LockTimeWindow(from: plusFrom, until: nil))
                    .accessibilityHidden(true)
            }
        } else {
            style(Text(verbatim: (plusFrom.map { Date() >= $0 } ?? false) ? "+" : "") + Text(target, style: .timer))
        }
    }
}

// MARK: - Small pieces

/// The coach's face on a disc with an ink ring.
struct LockFaceDisc: View {
    let image: String
    let fill: Color
    let size: CGFloat
    var zoom: CGFloat = 1
    var body: some View {
        Image(image).resizable().scaledToFill()
            .frame(width: size * zoom, height: size * zoom, alignment: .top)
            .frame(width: size - 4, height: size - 4, alignment: .top).clipShape(Circle())
            .frame(width: size, height: size)
            .background { Circle().fill(fill) }
            .overlay { Circle().strokeBorder(LockInk.ink, lineWidth: 2) }
            .overlay { Circle().strokeBorder(fill, lineWidth: 1.5).padding(-1.5) }
            .accessibilityHidden(true)
    }
}

/// `LockFaceDisc` through the clock's looks, drawn as two ladders: the disc's colour (four looks, plain circles) and
/// the face (two at most: the usual one, the shout when red), so the picture is not copied for every colour. `ring`
/// false is the compact island's small face (no ink ring, no outer ring).
struct LockFaceLadder: View {
    let rest: BarkbellWorkoutAttributes.Rest?
    let size: CGFloat
    var zoom: CGFloat = 1
    var ring = true
    let fill: (WorkoutClockPhase) -> Color
    let image: (WorkoutClockPhase) -> String

    var body: some View {
        let inner = ring ? size - 4 : size
        ZStack {
            ClockLadder(rest: rest, key: { AnyHashable(fill($0)) }) { phase in
                Circle().fill(fill(phase))
                    .overlay { if ring { Circle().strokeBorder(fill(phase), lineWidth: 1.5).padding(-1.5) } }
            }
            ClockLadder(rest: rest, key: { AnyHashable(image($0)) }) { phase in
                Image(image(phase)).resizable().scaledToFill()
                    .frame(width: size * zoom, height: size * zoom, alignment: .top)
                    .frame(width: inner, height: inner, alignment: .top).clipShape(Circle())
            }
            .frame(width: inner, height: inner)
            if ring { Circle().strokeBorder(LockInk.ink, lineWidth: 2) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// `.sticker`: Barlow 800 capitals on a colour, ink border, tilted.
struct LockSticker: View {
    let text: String
    var fill: Color = LockInk.lime
    var ink: Color = LockInk.ink
    var size: CGFloat = 12
    var body: some View {
        Text(verbatim: text).font(LockType.barlow(size, scaled: true)).tracking(size * 0.08).foregroundStyle(ink)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background { Rectangle().fill(fill) }
            .overlay { Rectangle().strokeBorder(LockInk.ink, lineWidth: 2) }
            .rotationEffect(.degrees(-2))
    }
}

/// Today's pack as three card slots, lit as earned.
struct LockPackSlots: View {
    let lit: Int
    var width: CGFloat = 14
    var height: CGFloat = 20
    var language = "en"
    var body: some View {
        HStack(spacing: width * 0.28) {
            ForEach(0..<3, id: \.self) { i in
                let on = i < lit
                RoundedRectangle(cornerRadius: width * 0.22)
                    .fill(on ? LockInk.lime : Color.clear)
                    .overlay {
                        if on {
                            RoundedRectangle(cornerRadius: width * 0.22).strokeBorder(LockInk.ink, lineWidth: 2)
                        } else {
                            RoundedRectangle(cornerRadius: width * 0.22)
                                .strokeBorder(LockInk.slot, style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 2]))
                        }
                    }
                    .frame(width: width, height: height)
                    .rotationEffect(.degrees(on ? (i == 1 ? 3 : -4) : 0))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: LockWords(language: language)("lock.a11y.pack", String(lit))))
    }
}

/// The face of a main key (LOG, GO, FINISH, START, DONE): a lime (or over-run) slab with an ink border.
struct LockMainKeyFace: View {
    let symbol: String
    let word: String
    var fill: Color = LockInk.lime
    var ink: Color = LockInk.ink
    var size: CGFloat = 26
    /// The arrow, the word and the border only (the slab is `LockMainKeySlab`, drawn under it). Not when dimmed: the
    /// dimmed key has no slab, and its ink is the slab's colour.
    var inkOnly = false
    @Environment(\.isLuminanceReduced) private var dim
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 21, weight: .black))
            Text(verbatim: word).font(LockType.anton(size)).tracking(size * 0.04).lineLimit(1).minimumScaleFactor(0.55)
                .padding(.horizontal, 5)
        }
        .foregroundStyle(dim ? fill : ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if !dim && !inkOnly { LockMainKeySlab(fill: fill) } }
        .overlay { shape.strokeBorder(dim ? fill : LockInk.ink, lineWidth: dim ? 2.5 : 3) }
        .contentShape(shape)
    }
}

/// A main key's slab: its colour, the darker strip at the bottom and the soft outer ring (nothing when dimmed).
struct LockMainKeySlab: View {
    let fill: Color
    @Environment(\.isLuminanceReduced) private var dim
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        if !dim {
            shape.fill(fill)
                .overlay(alignment: .bottom) { shape.fill(Color.black.opacity(0.22)).frame(height: 6).mask(shape) }
                .overlay { shape.strokeBorder(fill.opacity(0.45), lineWidth: 1.5).padding(-1.5) }
        } else {
            Color.clear
        }
    }
}

/// A quiet key (MISSED, UNDO, PAUSE): outlined, light ink.
struct LockQuietKeyFace: View {
    let symbol: String
    let word: String
    var height: CGFloat = 40
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .heavy))
            Text(verbatim: word).font(LockType.barlow(13, scaled: true)).tracking(1.3).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(LockInk.quietText)
        .padding(.horizontal, 12)
        .frame(height: height)
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(LockInk.quiet, lineWidth: 2) }
        .frame(height: 44)
        .contentShape(Rectangle())
    }
}

/// b34 (L4c): the quiet "↘ DROP 80?" key: a grey dashed outline, grey words, nothing lime (opt-in, never a nudge).
struct LockDropKeyFace: View {
    let word: String
    var height: CGFloat = 40
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.down.right").font(.system(size: 12, weight: .heavy))
            Text(verbatim: word).font(LockType.barlow(13, scaled: true)).tracking(1.3).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(LockInk.dim)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(LockInk.pausedLine, style: StrokeStyle(lineWidth: 2, dash: [4, 2.2])) }
        .frame(height: 44)
        .contentShape(Rectangle())
    }
}

/// A small dark key (− / + of a stepper, −15 / +15).
struct LockSmallKeyFace: View {
    let text: String
    var enabled = true
    var font: Font = LockType.mono(21)
    var width: CGFloat = 44
    var body: some View {
        Text(verbatim: text).font(font).foregroundStyle(enabled ? Color(white: 0.9) : LockInk.off)
            .frame(width: width - 6, height: 40)
            .background { RoundedRectangle(cornerRadius: 11).fill(enabled ? LockInk.key : LockInk.key.opacity(0.45)) }
            .frame(width: width, height: 46)
            .contentShape(Rectangle())
    }
}

// MARK: - The surface

/// The lock-screen card (also the banner on phones without an island, and StandBy's big card).
struct LockLoggerCard: View {
    let workoutID: UUID
    let state: LockState
    var stale = false
    @Environment(\.isLuminanceReduced) private var dim

    private var words: LockWords { LockWords(language: state.language) }
    private var rest: BarkbellWorkoutAttributes.Rest? { state.clock }

    var body: some View {
        Group {
            if state.phase == .done {
                LockDoneBody(state: state)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    LockHeader(workoutID: workoutID, state: state, stale: stale, faceSize: 28)
                        .frame(height: 28)
                    LockControls(workoutID: workoutID, state: state, stale: stale)
                        .frame(height: 98)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        // The card and its frame are drawn behind the keys and never take a tap: on the lock screen a tap that
        // misses every key opens the app (the activity's URL), so nothing decorative may sit above the keys.
        .background {
            ZStack {
                if state.phase == .paused {
                    // TASK-027: the paused bar's dashed grey outline.
                    Color.black
                    RoundedRectangle(cornerRadius: 20)
                        .strokeBorder(LockInk.pausedLine, style: StrokeStyle(lineWidth: 2.5, dash: [7, 5])).padding(4)
                } else {
                    // One ladder for the card's colour and its outline (both full-bleed, opaque).
                    ClockLadder(rest: rest, cover: true) { phase in
                        ClockLook.card(phase)
                            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(ClockLook.frame(phase), lineWidth: 2.5).padding(4) }
                    }
                }
            }
            .allowsHitTesting(false)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// Line 1: the coach's face, what is going on, the set count, today's pack.
struct LockHeader: View {
    let workoutID: UUID
    let state: LockState
    var stale = false
    var faceSize: CGFloat = 28
    var showsPack = true

    private var words: LockWords { LockWords(language: state.language) }
    private var rest: BarkbellWorkoutAttributes.Rest? { state.clock }

    var body: some View {
        HStack(spacing: 8) {
            if faceSize > 0 {
                LockFaceLadder(rest: rest, size: faceSize,
                               fill: { state.phase == .paused ? LockInk.pausedTag : ClockLook.accent($0) }, image: face)
            }
            switch state.phase {
            case .working:
                name
                // TASK-030: the first set's clock runs: its tag in the white look's paper. b34: a drop's tag is grey.
                LockSticker(text: state.workTag(words),
                            fill: state.drop != nil ? LockInk.quietText : rest != nil ? LockInk.paper
                                : state.warmup ? LockInk.yellow : LockInk.lime)
                    .layoutPriority(1)
            case .resting:
                ClockLadder(rest: rest, alignment: .leading) { phase in
                    LockSticker(text: restTitle(phase), fill: ClockLook.accent(phase), ink: ClockLook.ink(phase))
                }
                .fixedSize()
                .layoutPriority(1)
                nextText
            case .paused:
                name
            case .complete:
                LockSticker(text: words("lock.allIn"))
            case .cardio:
                LockSticker(text: words("lock.cardio"))
                name
            case .done:
                EmptyView()
            }
            Spacer(minLength: 2)
            if showsPack { LockPackSlots(lit: state.pack, language: state.language) }
        }
    }

    private var name: some View {
        Text(verbatim: state.exercise.uppercased(with: Locale(identifier: state.language)))
            .font(LockType.anton(19, scaled: true)).tracking(0.4).foregroundStyle(LockInk.text)
            .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.8)
    }
    private var setLabel: String { state.setTag(words) }
    /// REST (b34: ROUND REST, RESET), then the set the rest leads to ("SET 3 / 4"), RUNNING LATE, LATE.
    private func restTitle(_ phase: WorkoutClockPhase) -> String {
        switch phase {
        case .rest: state.restWord(words)
        case .set: setLabel
        case .runningLate: words.rest("rest.title.runningLate")
        case .late: words.rest("rest.title.late")
        }
    }
    private var nextText: some View {
        let target = state.nextLift.map { "· " + $0.uppercased(with: Locale(identifier: state.language)) } ?? state.nextSet ?? ""
        return (Text(verbatim: words("lock.next") + " ").foregroundStyle(LockInk.dim)
            + Text(verbatim: target).foregroundStyle(LockInk.text))
            .font(LockType.barlow(13, scaled: true)).tracking(1).lineLimit(1).minimumScaleFactor(0.7)
    }
    private func face(_ phase: WorkoutClockPhase) -> String {
        switch state.phase {
        case .complete: return WidgetArt.coach(state.coach, "smirk")
        case .resting where phase == .late: return "coach_\(state.coach)_shout"
        default: return "coach_\(state.coach)_avatar"
        }
    }
}

/// Line 2: the keys. The main key is always the right-hand slab.
struct LockControls: View {
    let workoutID: UUID
    let state: LockState
    var stale = false
    /// The expanded island's tighter rows (82 pt instead of 98; the quiet keys' 44 pt targets overlap the row edge).
    var compact = false
    /// Only the main key (the expanded island, device report 2026-11-28: the island no longer repeats the card).
    var keyOnly = false
    @Environment(\.isLuminanceReduced) private var dim

    private var words: LockWords { LockWords(language: state.language) }
    private var rest: BarkbellWorkoutAttributes.Rest? { state.clock }
    private var keySize: CGFloat { state.language == "es" ? 19 : 26 }
    private var quietHeight: CGFloat { compact ? 32 : 40 }

    var body: some View {
        if keyOnly {
            mainKey
        } else {
            rows
        }
    }

    private var rows: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: compact ? 4 : 8) {
                rowB.frame(height: compact ? 44 : 46).frame(maxWidth: .infinity, alignment: .leading)
                rowC.frame(height: compact ? 34 : 44).frame(maxWidth: .infinity, alignment: .leading)
            }
            mainKey.frame(width: state.phase == .complete ? (compact ? 100 : 112) : (compact ? 70 : 77))
        }
    }

    // MARK: rows

    @ViewBuilder private var rowB: some View {
        switch state.phase {
        case .working:
            HStack(spacing: 6) {
                weightStepper.frame(width: compact ? 138 : 144)
                repsStepper.frame(width: compact ? 108 : 114)
            }
        case .resting:
            HStack(spacing: 6) {
                clock().frame(maxWidth: .infinity, alignment: .leading)
                // TASK-027: −15 / +15 exist only while resting. Their faces leave at the rest's end with the system
                // switch (drawn under the buttons, which would lose their taps on that layer); the app ignores a tap
                // after the rest (`LiveWorkout`) and drops the keys at its next update.
                if let rest, rest.phase(at: Date()) == .rest {
                    adjustKey("−15", seconds: -15, label: "lock.a11y.restLess", id: "lock.rest.less")
                    adjustKey("+15", seconds: 15, label: "lock.a11y.restMore", id: "lock.rest.more")
                }
            }
        case .paused:
            Text(verbatim: words("lock.paused")).font(LockType.anton(40)).tracking(1.6).foregroundStyle(LockInk.dim)
                .lineLimit(1).minimumScaleFactor(0.5)
        case .complete:
            (Text(verbatim: "\(state.setsDone) / \(state.setsPlanned)").font(LockType.anton(40))
                + Text(verbatim: "  " + words("lock.sets")).font(LockType.barlow(13, scaled: true)).foregroundStyle(LockInk.dim))
                .foregroundStyle(LockInk.text).lineLimit(1).minimumScaleFactor(0.6)
        case .cardio:
            cardioClock
        case .done:
            EmptyView()
        }
    }

    @ViewBuilder private var rowC: some View {
        switch state.phase {
        case .working:
            HStack(spacing: 8) {
                if let row = state.rowID {
                    Button(intent: LockMissedSetIntent(workout: workoutID, row: row)) {
                        LockQuietKeyFace(symbol: "xmark", word: words("lock.missed"), height: quietHeight)
                    }
                    .buttonStyle(.plain).accessibilityLabel(Text(verbatim: words("lock.a11y.missed")))
                    .accessibilityIdentifier("lock.missed")
                    .layoutPriority(1)
                }
                info
                // TASK-030: the workout's first set: its white clock, beside LOG (the keys keep their places).
                if rest != nil {
                    clock(size: compact ? 30 : 38, alignment: .trailing)
                }
            }
        case .paused:
            EmptyView()
        case .resting, .complete:
            HStack(spacing: 8) {
                if let undo = state.undo, let row = state.undoRowID {
                    Button(intent: LockUndoIntent(workout: workoutID, row: row)) {
                        LockQuietKeyFace(symbol: "arrow.uturn.backward", word: words("lock.undo") + " " + undo, height: quietHeight)
                    }
                    .buttonStyle(.plain).accessibilityLabel(Text(verbatim: words("lock.a11y.undo", undo)))
                    .accessibilityIdentifier("lock.undo")
                }
                // b34 (L4c): after an exercise's last set, one quiet grey key beside UNDO; −15 / +15 and GO stay put.
                if state.phase == .resting, let kg = state.dropOffer, let row = state.dropOfferRowID {
                    let word = words("lock.drop.offer", kg)
                    Button(intent: LockAddDropIntent(workout: workoutID, row: row)) {
                        LockDropKeyFace(word: word, height: quietHeight)
                    }
                    .buttonStyle(.plain).frame(width: 126)
                    .accessibilityLabel(Text(verbatim: word)).accessibilityIdentifier("lock.drop.add")
                }
            }
        case .cardio:
            if let cardio = state.cardio {
                if cardio.run == .ready {
                    Text(verbatim: words("lock.cardioHint", String(max(1, cardio.goalSeconds / 60))))
                        .font(LockType.barlow(12.5, scaled: true)).tracking(1).foregroundStyle(LockInk.dim)
                        .lineLimit(2).minimumScaleFactor(0.7)
                } else {
                    Button(intent: LockCardioIntent(workout: workoutID, kind: cardio.run == .paused ? "start" : "pause")) {
                        LockQuietKeyFace(symbol: cardio.run == .paused ? "play.fill" : "pause.fill",
                                         word: words(cardio.run == .paused ? "lock.resume" : "lock.pause"), height: quietHeight)
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("lock.cardio.toggle")
                }
            }
        case .done:
            EmptyView()
        }
    }

    /// LAST 195 × 8, or NEXT · LEG CURL on the exercise's last set.
    @ViewBuilder private var info: some View {
        // b34: what logging leads to in a superset, or the set a drop follows, comes first (L1, L2, L5: label 13 pt,
        // value 13.5 pt in the text white).
        let lines: (String, String)? = state.nextLift.map { (words("lock.next") + " ·", $0.uppercased(with: Locale(identifier: state.language))) }
            ?? state.last.map { (words("lock.last"), $0) }
        if let label = state.flowLabel, let value = state.flowValue {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: label).font(LockType.barlow(13, scaled: true)).tracking(1.3).foregroundStyle(LockInk.dim)
                Text(verbatim: value).font(LockType.barlow(13.5, scaled: true)).tracking(1).foregroundStyle(LockInk.text)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
        } else if let (label, value) = lines {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: label).foregroundStyle(LockInk.dim)
                Text(verbatim: value).foregroundStyle(Color(white: 0.9))
            }
            .font(LockType.barlow(12.5, scaled: true)).tracking(1).lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    private func adjustKey(_ text: String, seconds: Int, label: String, id: String) -> some View {
        ZStack {
            ClockLadder(rest: rest, key: { AnyHashable($0 == .rest) }) { phase in
                if phase == .rest { LockSmallKeyFace(text: text, font: LockType.mono(14)) } else { Color.clear.frame(width: 44, height: 46) }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            Button(intent: LockRestAdjustIntent(workout: workoutID, seconds: seconds)) {
                Color.black.opacity(0.002).frame(width: 44, height: 46).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(Text(verbatim: words(label))).accessibilityIdentifier(id)
        }
        .frame(width: 44, height: 46)
    }

    // MARK: steppers

    private var weightStepper: some View {
        let row = state.rowID
        // b29: a body-weight move's load ("BW+10") reads in the column, steppers off, as plain BW does.
        let body = state.weight.isEmpty || state.weight.hasPrefix(words("lock.bw"))
        let off = state.timed || body
        return HStack(spacing: 0) {
            stepKey(text: "−", enabled: !off && state.canLighter && row != nil, label: "lock.a11y.lighter", id: "lock.weight.less") {
                LockWeightIntent(workout: workoutID, row: row ?? UUID(), step: -1)
            }
            valueColumn(label: off ? words("lock.load") : state.unit,
                        value: off ? (state.weight.isEmpty ? words("lock.bw") : state.weight) : state.weight, muted: off)
            stepKey(text: "+", enabled: !off && state.canHeavier && row != nil, label: "lock.a11y.heavier", id: "lock.weight.more") {
                LockWeightIntent(workout: workoutID, row: row ?? UUID(), step: 1)
            }
        }
        .background { RoundedRectangle(cornerRadius: 13).fill(dim ? Color.clear : LockInk.card) }
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(LockInk.line, lineWidth: 1.5) }
    }

    private var repsStepper: some View {
        let row = state.rowID
        return HStack(spacing: 0) {
            stepKey(text: "−", enabled: state.canFewer && row != nil,
                    label: state.timed ? "lock.a11y.secLess" : "lock.a11y.fewer", id: "lock.reps.less") {
                LockRepsIntent(workout: workoutID, row: row ?? UUID(), step: -1)
            }
            valueColumn(label: words(state.timed ? "lock.sec" : "lock.reps"), value: state.reps, muted: false)
            stepKey(text: "+", enabled: row != nil, label: state.timed ? "lock.a11y.secMore" : "lock.a11y.more", id: "lock.reps.more") {
                LockRepsIntent(workout: workoutID, row: row ?? UUID(), step: 1)
            }
        }
        .background { RoundedRectangle(cornerRadius: 13).fill(dim ? Color.clear : LockInk.card) }
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(LockInk.line, lineWidth: 1.5) }
    }

    private func stepKey<I: AppIntent>(text: String, enabled: Bool, label: String, id: String, intent: () -> I) -> some View {
        // Never `.disabled`: on the lock screen a tap on a disabled key falls through to the activity's URL and opens
        // the app. A dimmed key stays a button whose tap changes nothing (`LiveWorkout` ignores a step it cannot take).
        Button(intent: intent()) { LockSmallKeyFace(text: text, enabled: enabled) }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: words(label))).accessibilityIdentifier(id)
    }

    private func valueColumn(label: String, value: String, muted: Bool) -> some View {
        VStack(spacing: 1) {
            Text(verbatim: label).font(LockType.barlow(9.5, scaled: true)).tracking(1.3).foregroundStyle(LockInk.dim)
                .lineLimit(1).minimumScaleFactor(0.6).dynamicTypeSize(...DynamicTypeSize.xLarge)
            Text(verbatim: value).font(LockType.anton(24)).foregroundStyle(muted ? Color(white: 0.55) : .white)
                .lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: clocks

    /// The workout clock (TASK-027), system-driven: lime counting down the rest, paper white counting down the time
    /// the set should take, then "+m:ss" from the set's end in yellow, and in red with the digits leaning (never red
    /// on CHILL). Always-On coarsens running timers, so the dimmed surface prints the clock time it counts to (or
    /// from) instead. TASK-030: the first set's clock is white throughout and shows "+" past zero (`ClockSign`).
    @ViewBuilder private func clock(size: CGFloat = 50, alignment: Alignment = .leading) -> some View {
        if let rest {
            ClockLadder(rest: rest, alignment: alignment) { phase in
                clockFace(phase, target: rest.countTarget(phase), plusFrom: phase.isLate ? .distantPast : phase == .set ? rest.plusFrom : nil,
                          size: size, alignment: alignment)
            }
            .allowsHitTesting(false)
            .accessibilityIdentifier(rest.first == true ? "lock.first.clock" : "lock.rest.clock")
        }
    }

    /// `plusFrom`: when the "+" shows (nil: never). TASK-030's first set switches it at zero by itself (`ClockSign`).
    @ViewBuilder private func clockFace(_ phase: WorkoutClockPhase, target: Date, plusFrom: Date?, size: CGFloat,
                                        alignment: Alignment) -> some View {
        if dim {
            VStack(alignment: alignment.horizontal, spacing: 0) {
                ClockSign(from: plusFrom, alignment: alignment) { plus in
                    Text(verbatim: words.rest(plus ? "rest.dim.since" : "rest.dim.until"))
                        .font(LockType.barlow(11)).tracking(1.4).foregroundStyle(LockInk.dim)
                }
                // Device report 2026-11-28 (memory): the clock time as plain words, not a live `.time` text. Inside
                // the clock's switched looks a live time text cost the extension about 16 MB on the simulator.
                Text(verbatim: LockClockTime.text(target, language: state.language))
                    .font(LockType.anton(min(30, size * 0.62))).lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(ClockLook.accent(phase))
            }
            .frame(maxWidth: .infinity, alignment: alignment)
        } else {
            ClockDigits(target: target, plusFrom: plusFrom, alignment: alignment) {
                $0.font(LockType.anton(size)).tracking(size * 0.03).monospacedDigit().foregroundStyle(ClockLook.accent(phase))
            }
                .shadow(color: .black, radius: 0, x: size * 0.05, y: size * 0.05)
                .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
                .lineLimit(1).minimumScaleFactor(0.5)
                // LATE leans the digits (about 9°), and nothing else.
                .transformEffect(phase == .late ? CGAffineTransform(a: 1, b: 0, c: -0.16, d: 1, tx: 6, ty: 0) : .identity)
                .frame(maxWidth: .infinity, alignment: alignment)
        }
    }

    @ViewBuilder private var cardioClock: some View {
        if let cardio = state.cardio {
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Group {
                    if cardio.run == .running, let since = cardio.since {
                        Text(timerInterval: since.addingTimeInterval(-Double(cardio.elapsed))...Date.distantFuture,
                             countsDown: false)
                    } else {
                        Text(verbatim: String(format: "%d:%02d", cardio.elapsed / 60, cardio.elapsed % 60))
                    }
                }
                .font(LockType.anton(50)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(cardio.run == .paused ? Color(white: 0.55) : LockInk.lime)
                .frame(width: 118, alignment: .leading)
                Text(verbatim: words("lock.of") + " " + String(format: "%d:%02d", cardio.goalSeconds / 60, cardio.goalSeconds % 60))
                    .font(LockType.barlow(13, scaled: true)).tracking(1).foregroundStyle(LockInk.dim).lineLimit(1)
            }
        }
    }

    // MARK: main key

    @ViewBuilder private var mainKey: some View {
        switch state.phase {
        case .working:
            if let row = state.rowID, state.drop != nil {
                // b34: LOG on the drop card logs the drop (the set it follows stays as it was).
                Button(intent: LockLogDropIntent(workout: workoutID, row: row)) {
                    LockMainKeyFace(symbol: "checkmark", word: words("lock.log"), size: keySize)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: words("lock.a11y.log", (state.weight.isEmpty ? words("lock.bw") : state.weight) + " × " + state.reps)))
                .accessibilityIdentifier("lock.log")
            } else if let row = state.rowID {
                Button(intent: LockLogSetIntent(workout: workoutID, row: row)) {
                    LockMainKeyFace(symbol: "checkmark", word: words("lock.log"), size: keySize)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: words("lock.a11y.log", state.timed ? state.reps + " S" : (state.weight.isEmpty ? words("lock.bw") : state.weight) + " × " + state.reps)))
                .accessibilityIdentifier("lock.log")
            }
        case .resting:
            // The key's face changes colour at the deadline through the timer-driven mask, which SpringBoard draws as
            // its own live layer; a tap on that layer opens the app instead of reaching the button. So the face is
            // drawn underneath (no hit testing) and the button on top is a plain, almost invisible slab.
            ZStack {
                // Device report 2026-11-28 (memory): the slab's colour changes at every switch, its ink (arrow, word,
                // border) only on red, where the whole key is drawn again: two ladders instead of four copies of the
                // key. Dimmed (Always-On) there is no slab, and the ink is the slab's colour.
                ClockLadder(rest: rest,
                            key: { dim ? AnyHashable(0) : AnyHashable(ClockLook.accent($0)) }) { phase in
                    LockMainKeySlab(fill: ClockLook.accent(phase))
                }
                .overlay {
                    ClockLadder(rest: rest,
                                key: { AnyHashable(dim ? ClockLook.accent($0) : ClockLook.ink($0)) }) { phase in
                        Group {
                            if phase == .late || dim {
                                LockMainKeyFace(symbol: "arrow.right", word: words("lock.go"), fill: ClockLook.accent(phase),
                                                ink: ClockLook.ink(phase), size: keySize)
                            } else {
                                LockMainKeyFace(symbol: "arrow.right", word: words("lock.go"), fill: .clear,
                                                ink: ClockLook.ink(phase), size: keySize, inkOnly: true)
                            }
                        }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                Button(intent: LockGoIntent(workout: workoutID)) {
                    RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.002))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain).accessibilityLabel(Text(verbatim: words("lock.a11y.go")))
                .accessibilityIdentifier("lock.go")
            }
        case .paused:
            Button(intent: LockResumeIntent(workout: workoutID)) {
                LockMainKeyFace(symbol: "play.fill", word: words("lock.resume"), size: state.language == "es" ? 19 : 22)
            }
            .buttonStyle(.plain).accessibilityLabel(Text(verbatim: words("lock.a11y.resume")))
            .accessibilityIdentifier("lock.resume")
        case .complete:
            Button(intent: LockFinishIntent(workout: workoutID)) {
                LockMainKeyFace(symbol: "flag.fill", word: words("lock.finish"), size: state.language == "es" ? 20 : 24)
            }
            .buttonStyle(.plain).accessibilityLabel(Text(verbatim: words("lock.a11y.finish")))
            .accessibilityIdentifier("lock.finish")
        case .cardio:
            let began = state.cardio.map { $0.run != .ready } ?? false
            Button(intent: LockCardioIntent(workout: workoutID, kind: began ? "done" : "start")) {
                LockMainKeyFace(symbol: began ? "checkmark" : "play.fill",
                                word: words(began ? "lock.done" : "lock.start"), size: state.language == "es" ? 19 : 24)
            }
            .buttonStyle(.plain).accessibilityIdentifier(began ? "lock.cardio.done" : "lock.cardio.start")
        case .done:
            EmptyView()
        }
    }
}

/// DONE!: the proud face in a burst of lime rays, the cards in today's pack, and where to open it.
struct LockDoneBody: View {
    let state: LockState
    private var words: LockWords { LockWords(language: state.language) }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                LockRays().fill(LockInk.lime.opacity(0.55))
                    .frame(width: 118, height: 118)
                    .mask { RadialGradient(colors: [.black, .black, .clear], center: .center, startRadius: 0, endRadius: 59) }
                LockFaceDisc(image: WidgetArt.coach(state.coach, "proud"), fill: LockInk.lime, size: 78, zoom: 1.35)
                    .background { Circle().fill(Color.black).offset(x: 3, y: 4) }
            }
            .frame(width: 92, height: 92)
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    ForEach(Array([CGSize(width: 3, height: 3), CGSize(width: -1.5, height: 0), CGSize(width: 1.5, height: 0),
                                   CGSize(width: 0, height: -1.5), CGSize(width: 0, height: 1.5)].enumerated()), id: \.offset) { i, o in
                        Text(verbatim: words("lock.doneSfx")).foregroundStyle(i == 0 ? LockInk.lime : LockInk.ink).offset(o)
                    }
                    Text(verbatim: words("lock.doneSfx")).foregroundStyle(.white)
                }
                .font(LockType.bangers(44)).rotationEffect(.degrees(-5))
                HStack(spacing: 8) {
                    LockSticker(text: cardsText, size: 14)
                    if state.cards > 0 { LockPackSlots(lit: state.cards, language: state.language) }
                }
                Text(verbatim: words(state.cards > 0 ? "lock.tip" : "lock.tipNoPack").uppercased(with: Locale(identifier: state.language)))
                    .font(LockType.barlow(12.5, scaled: true)).tracking(1.2).foregroundStyle(LockInk.quietText)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 112)
        .accessibilityElement(children: .combine)
    }

    private var cardsText: String {
        switch state.cards {
        case 0: words("lock.noPack")
        case 1: words("lock.card")
        default: words("lock.cards", String(state.cards))
        }
    }
}

/// Comic speed rays around the hero face.
struct LockRays: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY), r = max(rect.width, rect.height)
        for i in 0..<16 {
            let a = Double(i) / 16 * 2 * .pi, w = 0.12
            path.move(to: c)
            path.addLine(to: CGPoint(x: c.x + r * cos(a - w), y: c.y + r * sin(a - w)))
            path.addLine(to: CGPoint(x: c.x + r * cos(a + w), y: c.y + r * sin(a + w)))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - Dynamic Island pieces

/// Compact leading: the coach's small face and the set count ("2/4").
struct LockIslandLeading: View {
    let state: LockState
    var stale = false
    private var rest: BarkbellWorkoutAttributes.Rest? { state.clock }
    var body: some View {
        HStack(spacing: 4) {
            LockFaceLadder(rest: rest, size: 22, ring: false,
                           fill: { state.phase == .paused ? LockInk.pausedTag : ClockLook.accent($0) },
                           image: { $0 == .late ? "coach_\(state.coach)_shout" : "coach_\(state.coach)_avatar" })
            if state.phase == .working || state.phase == .resting {
                Text(verbatim: "\(state.setIndex)/\(state.setTotal)").font(LockType.mono(13)).foregroundStyle(state.warmup ? LockInk.yellow : LockInk.lime)
            }
        }
    }
}

/// Compact trailing / minimal: the rest clock while resting, otherwise today's pack (or the cardio clock).
struct LockIslandTrailing: View {
    let state: LockState
    var stale = false
    var minimal = false
    private var words: LockWords { LockWords(language: state.language) }
    var body: some View {
        switch state.phase {
        case .resting, .working where state.clock != nil:
            if let rest = state.clock {
                // TASK-027: the island's clock in the same four looks (the island's lighter red on black). TASK-030:
                // also the first set's (white, "+" past zero).
                ClockLadder(rest: rest, alignment: .trailing) { phase in
                    let plus = phase == .set && !minimal && (rest.plusFrom.map { Date() >= $0 } ?? false)
                    Group {
                        let late = phase.isLate || plus
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            if !minimal {
                                Text(verbatim: words.rest(phase == .rest ? "rest.short.running" : phase.isLate ? "rest.short.late" : "rest.short.set"))
                                    .font(LockType.mono(11))
                            }
                            (Text(verbatim: late && !minimal ? "+" : "") + Text(rest.countTarget(phase), style: .timer))
                                .font(LockType.mono(minimal ? 12 : (late ? 14 : 13))).monospacedDigit()
                                .multilineTextAlignment(.trailing)
                                .frame(width: minimal ? 34 : (late ? 46 : 36), alignment: .trailing)
                                .minimumScaleFactor(0.6)
                        }
                        .foregroundStyle(phase == .late ? LockInk.overRed : ClockLook.accent(phase))
                    }
                }
            }
        case .paused:
            if minimal {
                Image(systemName: "pause.fill").font(.system(size: 11, weight: .black)).foregroundStyle(LockInk.dim)
            } else {
                Text(verbatim: words("lock.paused")).font(LockType.mono(11)).foregroundStyle(LockInk.dim)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
        case .cardio:
            if let cardio = state.cardio, cardio.run == .running, let since = cardio.since {
                Text(timerInterval: since.addingTimeInterval(-Double(cardio.elapsed))...Date.distantFuture, countsDown: false)
                    .font(LockType.mono(minimal ? 11 : 13)).foregroundStyle(LockInk.lime).monospacedDigit()
                    .frame(width: minimal ? 34 : 44, alignment: .trailing).minimumScaleFactor(0.6)
            } else {
                LockPackSlots(lit: state.pack, width: 7, height: 10, language: state.language)
            }
        case .working:
            if minimal {
                Text(verbatim: "\(state.setIndex)/\(state.setTotal)").font(LockType.mono(11)).foregroundStyle(LockInk.lime)
                    .minimumScaleFactor(0.6)
            } else {
                LockPackSlots(lit: state.pack, width: 8, height: 11, language: state.language)
            }
        case .complete, .done:
            LockPackSlots(lit: state.phase == .done ? state.cards : state.pack, width: minimal ? 6 : 8, height: minimal ? 9 : 11,
                          language: state.language)
        }
    }
}

/// Expanded island, bottom region: what is going on in one line (the clock, or the set's numbers) and the main key.
/// Device report 2026-11-28 (the phone killed the extension for memory): it no longer repeats the lock card's rows of
/// keys; the island draws its current look only, and the card on the lock screen keeps every key.
struct LockIslandBottom: View {
    let workoutID: UUID
    let state: LockState
    var stale = false
    private var words: LockWords { LockWords(language: state.language) }

    var body: some View {
        if state.phase == .done {
            LockDoneBody(state: state).scaleEffect(0.72, anchor: .leading).frame(height: 82).padding(.horizontal, 10)
        } else {
            HStack(spacing: 10) {
                line.lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity, alignment: .leading)
                LockControls(workoutID: workoutID, state: state, stale: stale, compact: true, keyOnly: true)
                    .frame(width: state.phase == .complete ? 100 : 70, height: 62)
            }
            .frame(height: 70)
            .padding(.horizontal, 10).padding(.bottom, 2)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
    }

    @ViewBuilder private var line: some View {
        switch state.phase {
        case .resting, .working where state.clock != nil:
            if let rest = state.clock {
                let phase = rest.phase(at: Date())
                let plus = phase.isLate || (rest.plusFrom.map { Date() >= $0 } ?? false)
                (Text(verbatim: plus ? "+" : "") + Text(rest.countTarget(phase), style: .timer))
                    .font(LockType.anton(40)).tracking(1.2).monospacedDigit()
                    .foregroundStyle(phase == .late ? LockInk.overRed : ClockLook.accent(phase))
            }
        case .working:
            Text(verbatim: state.timed ? state.reps + " S"
                 : (state.weight.isEmpty ? words("lock.bw")
                    : state.weight.hasPrefix(words("lock.bw")) ? state.weight : state.weight + " " + state.unit) + " × " + state.reps)
                .font(LockType.anton(30)).foregroundStyle(LockInk.text)
        case .paused:
            Text(verbatim: words("lock.paused")).font(LockType.anton(30)).tracking(1.2).foregroundStyle(LockInk.dim)
        case .complete:
            Text(verbatim: "\(state.setsDone) / \(state.setsPlanned)").font(LockType.anton(34)).foregroundStyle(LockInk.text)
        case .cardio:
            if let cardio = state.cardio, cardio.run == .running, let since = cardio.since {
                Text(timerInterval: since.addingTimeInterval(-Double(cardio.elapsed))...Date.distantFuture, countsDown: false)
                    .font(LockType.anton(40)).monospacedDigit().foregroundStyle(LockInk.lime)
            } else if let cardio = state.cardio {
                Text(verbatim: String(format: "%d:%02d", cardio.elapsed / 60, cardio.elapsed % 60))
                    .font(LockType.anton(40)).monospacedDigit().foregroundStyle(Color(white: 0.55))
            }
        case .done:
            EmptyView()
        }
    }
}

/// Expanded island, top corners (beside the camera): the face and what is going on on the left, the sticker and the
/// pack on the right. Kept to one line so the keys below get the height.
struct LockIslandTop: View {
    let state: LockState
    var stale = false
    let leading: Bool
    private var words: LockWords { LockWords(language: state.language) }
    private var rest: BarkbellWorkoutAttributes.Rest? { state.clock }

    var body: some View {
        if state.phase == .done {
            EmptyView()
        } else if leading {
            HStack(spacing: 7) {
                LockFaceLadder(rest: rest, size: 30,
                               fill: { state.phase == .paused ? LockInk.pausedTag : ClockLook.accent($0) },
                               image: { $0 == .late ? "coach_\(state.coach)_shout"
                                   : state.phase == .complete ? WidgetArt.coach(state.coach, "smirk") : "coach_\(state.coach)_avatar" })
                Text(verbatim: title).font(LockType.anton(16)).tracking(0.3).foregroundStyle(LockInk.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.leading, 6)
        } else {
            HStack(spacing: 6) {
                switch state.phase {
                case .working:
                    LockSticker(text: state.workTag(words),
                                fill: state.drop != nil ? LockInk.quietText : rest != nil ? LockInk.paper
                                    : state.warmup ? LockInk.yellow : LockInk.lime, size: 11)
                case .resting:
                    ClockLadder(rest: rest, alignment: .trailing) { phase in
                        LockSticker(text: title(phase), fill: ClockLook.accent(phase), ink: ClockLook.ink(phase), size: 11)
                    }
                    .layoutPriority(1)
                case .paused:
                    LockSticker(text: words("lock.paused"), fill: LockInk.pausedTag, ink: LockInk.paper, size: 11)
                case .complete:
                    LockSticker(text: words("lock.allIn"), size: 11)
                case .cardio:
                    LockSticker(text: words("lock.cardio"), size: 11)
                case .done:
                    EmptyView()
                }
                LockPackSlots(lit: state.pack, width: 11, height: 16, language: state.language)
            }
            .padding(.trailing, 6)
        }
    }

    private func title(_ phase: WorkoutClockPhase) -> String {
        switch phase {
        case .rest: state.restWord(words)
        case .set: state.setTag(words)
        // The island's corner is narrow: yellow says LATE too (its colour, the "+" and no lean tell it from red).
        case .runningLate: words.rest("rest.short.late")
        case .late: words.rest("rest.title.late")
        }
    }

    /// The exercise, or while resting what comes next ("NEXT 205 × 8", "NEXT · HIP THRUST").
    private var title: String {
        let locale = Locale(identifier: state.language)
        if state.phase == .resting {
            let next = state.nextLift.map { "· " + $0.uppercased(with: locale) } ?? state.nextSet ?? ""
            return words("lock.next") + " " + next
        }
        return state.exercise.uppercased(with: locale)
    }
}
