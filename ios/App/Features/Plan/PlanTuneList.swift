// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import OpenGymCore
import SwiftUI

// b34 (`docs/02` §5.57, `b34_superset_dropset_v4.html` C3, R3): what a linked pair adds to the Plan tab's workout list
// — paper A1 / A2 tags on the pictures, the chain key on the joint between the two cards, and the line under the
// pair. Unlinked moves get nothing new. Values are the prototype's CSS (`planRow`, `linkKey`, `pairLine`, `.num.pp`,
// `.link.chain` / `.chainw`, `.risk`); 1 CSS px = 1 pt.

/// One linked group of the workout as the list draws it under its last member.
struct PlanPairSummary {
    /// The group's first move (its TUNE IT model carries the rest, the reset, the risk and the safer partner).
    let first: PlanMoveTuning
    /// The riskiest joint's model (the first risky one), nil for a calm group.
    let risky: PlanMoveTuning?
    /// Rounds: the members' largest set count.
    let rounds: Int
}

extension TrainingStore {
    /// The groups of a plan workout keyed by their last member's slot (where the list hangs the pair's line).
    func planPairSummaries(_ workout: PlanWorkout) -> [UUID: PlanPairSummary] {
        let badges = planSupersets(workout.moves)
        var result: [UUID: PlanPairSummary] = [:]
        var start: Int?
        for (i, badge) in badges.enumerated() {
            guard let badge else { start = nil; continue }
            if badge.member == 1 { start = i }
            guard badge.member == badge.size, let s = start,
                  let first = try? planMoveTuning(slotID: workout.moves[s].id, routineID: workout.id) else { continue }
            let joints = (s..<i).compactMap { try? planMoveTuning(slotID: workout.moves[$0].id, routineID: workout.id) }
            result[workout.moves[i].id] = PlanPairSummary(
                first: first, risky: joints.first { $0.risk != nil },
                rounds: workout.moves[s...i].map(\.sets).max() ?? 0)
        }
        return result
    }
}

/// `.num.pp`: the A1 / A2 tag on a linked move's picture — 24 × 20, paper, 2 pt ink, radius 6, −6°, `1.5 1.5 0 #000`,
/// Mono 800 11 ink.
struct PlanPairTag: View {
    let tag: String
    var body: some View {
        Text(verbatim: tag).font(BBFont.face(.mono(800), 11, relativeTo: .caption2)).foregroundStyle(BBColor.ink)
            .lineLimit(1).fixedSize()
            .frame(width: 24, height: 20)
            .bbBox(6, fill: BBColor.paper, border: BBColor.ink, width: 2, shadow: CGSize(width: 1.5, height: 1.5),
                   shadowColor: .black)
            .rotationEffect(.degrees(-6))
            .accessibilityHidden(true)
    }
}

/// `.link.chain` / `.link.chainw`: the 32 pt round key on the joint between two linked cards — paper (yellow for a risky
/// pair, with a small yellow "!" sticker), 2.5 pt ink, `0 3 0 #000`, the 17 pt chain in ink.
struct PlanChainKey: View {
    let risky: Bool
    var body: some View {
        PlanTuneIcon(.link, size: 17, stroke: 2.8).foregroundStyle(BBColor.ink)
            .frame(width: 32, height: 32)
            .background {
                ZStack {
                    Circle().fill(Color.black).offset(y: 3)
                    Circle().fill(risky ? BBColor.yellow : BBColor.paper)
                    Circle().strokeBorder(BBColor.ink, lineWidth: 2.5)
                }
            }
            .overlay(alignment: .topLeading) {
                if risky {
                    // `.risk` at 16 × 16 (Anton 11), 25 pt right of the key and 4.7 pt above it, +6°.
                    Text(verbatim: "!").font(BBFont.face(.anton, 11, relativeTo: .caption2)).foregroundStyle(BBColor.ink)
                        .frame(width: 16, height: 16)
                        .bbBox(4, fill: BBColor.yellow, border: BBColor.ink, width: 2,
                               shadow: CGSize(width: 1.5, height: 1.5), shadowColor: .black)
                        .rotationEffect(.degrees(6))
                        .offset(x: 25, y: -4.7)
                }
            }
    }
}

/// `.mini` as `pairLine()` draws it: Barlow 800 13 / 1.2, .06em, ink on paper (yellow for HEAVY PAIR), 2 pt ink,
/// `2 2 0 #000`, padding 0 5, radius 4, −2°.
struct PlanMiniTag: View {
    let text: String
    let fill: Color
    var body: some View {
        Text(verbatim: text).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(0.78)
            .foregroundStyle(BBColor.ink).lineLimit(1).fixedSize()
            .frame(height: 15.6)
            .padding(.horizontal, 5 + 2).padding(.vertical, 2)
            .bbBox(4, fill: fill, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 2), shadowColor: .black)
            .rotationEffect(.degrees(-2))
    }
}

/// Under a linked group's last card: `[SUPERSET] 3 rounds · rest 1:30 after each`, or for a risky pair
/// `[HEAVY PAIR] <why>`, the safer partner with SWAP IN, and "Keeping it? Then 0:30 between them …".
/// Tapping a time steps it through its choices.
struct PlanPairFooter: View {
    let pair: PlanPairSummary
    let routineID: UUID
    /// After a change (the page reloads).
    let changed: () -> Void
    let failed: () -> Void
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    @SoundFX private var effects

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }
    private var language: ExerciseLanguage { copy.spanish ? .spanish : .english }

    var body: some View {
        if let risky = pair.risky, let risk = risky.risk { riskBlock(risky, risk) } else { calm }
    }

    // MARK: Calm pair

    private var calm: some View {
        let time = PlanTuneWords.clock(pair.first.restSeconds)
        let rounds = pair.rounds == 1 ? copy.text("superset.rounds.one") : copy.text("superset.rounds.other", String(pair.rounds))
        return HStack(spacing: 8) {
            PlanMiniTag(text: copy.text("superset.tag"), fill: BBColor.paper)
            Text(verbatim: rounds).font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.dim)
            Button {
                click(choice: false)
                write {
                    try store.setSupersetRest(slotID: pair.first.slotID, routineID: routineID,
                                              seconds: PlanTuneWords.next(after: pair.first.restSeconds, in: TrainingStore.supersetRestChoices))
                }
            } label: {
                Text(verbatim: time).font(BBFont.face(.mono(800), 14, relativeTo: .subheadline)).foregroundStyle(BBColor.text)
                    .frame(height: 16)
                    .overlay(alignment: .bottom) { dashes(BBColor.dim).offset(y: 1.5) }
                    .padding(.bottom, 1.5)
                    .contentShape(Rectangle().inset(by: -12))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(verbatim: copy.text("plan.tune.restA11y", time)))
            .accessibilityIdentifier("plan.workout.pairRest")
            Text(verbatim: copy.text("superset.afterEach")).font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline))
                .foregroundStyle(BBColor.dim)
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan.workout.pairLine")
    }

    // MARK: Risky pair

    @ViewBuilder private func riskBlock(_ joint: PlanMoveTuning, _ risk: SupersetRisk) -> some View {
        let words = PlanTuneWords(copy: copy, locale: locale)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PlanMiniTag(text: copy.text("superset.heavy"), fill: BBColor.yellow)
                Text(verbatim: words.riskReason(risk)).font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline))
                    .foregroundStyle(BBColor.dim).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("plan.workout.heavyPair")
            if let safer = joint.saferExerciseID {
                saferCard(joint, safer).padding(.top, 9.4)
            }
            keepLine(joint).padding(.top, joint.saferExerciseID == nil ? 9.4 : 5)
        }
    }

    /// The safer partner: card fill, 1.5 pt `#292934`, radius 12, padding 8 10 8 12; 34 pt picture; caption Barlow 800 12
    /// .1em dim over "<A> + <partner>" in Barlow 700 16; the lime SWAP IN key.
    private func saferCard(_ joint: PlanMoveTuning, _ safer: String) -> some View {
        let a = store.displayName(exerciseID: joint.exerciseID, language: language)
        let b = store.displayName(exerciseID: safer, language: language)
        return HStack(spacing: 10) {
            LibraryThumb(exercise: safer)
                .frame(width: 30, height: 30).clipShape(RoundedRectangle(cornerRadius: 4))
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(BBColor.ink, lineWidth: 2) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: copy.text("superset.safer")).font(BBFont.face(.barlow(800), 12, relativeTo: .caption))
                    .tracking(1.2).textCase(.uppercase).foregroundStyle(BBColor.dim).lineLimit(1)
                    .frame(height: 13.8)
                Text(verbatim: a + " + " + b).font(BBFont.face(.barlow(700), 16, relativeTo: .body))
                    .foregroundStyle(BBColor.text).lineLimit(2).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                click(choice: true)
                write { try store.swapInPartner(slotID: joint.slotID, routineID: routineID, exerciseID: safer) }
            } label: {
                Text(verbatim: copy.text("superset.swapIn")).font(BBFont.face(.barlow(800), 13, relativeTo: .caption))
                    .tracking(1.3).foregroundStyle(BBColor.ink).lineLimit(1).fixedSize()
                    .padding(.horizontal, 9 + 2).padding(.vertical, 5 + 2)
                    .bbBox(8, fill: BBColor.lime, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 2),
                           shadowColor: .black)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(verbatim: copy.text("superset.swapIn") + ": " + b))
            .accessibilityIdentifier("plan.workout.swapIn")
        }
        .padding(.top, 8 + 1.5).padding(.bottom, 8 + 1.5).padding(.leading, 12 + 1.5).padding(.trailing, 10 + 1.5)
        .frame(minHeight: 53)
        .bbBox(12, fill: BBColor.card, border: BBColor.line, width: 1.5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan.workout.saferPartner")
    }

    /// "Keeping it? Then 0:30 between them to reset — form first." (0:30 taps through the reset choices; with no reset
    /// the whole line steps it back on).
    @ViewBuilder private func keepLine(_ joint: PlanMoveTuning) -> some View {
        let step = {
            click(choice: false)
            write {
                try store.setSupersetGap(slotID: joint.slotID, routineID: routineID,
                                         seconds: PlanTuneWords.next(after: joint.gapSeconds, in: TrainingStore.supersetGapChoices))
            }
        }
        if joint.gapSeconds > 0 {
            let time = PlanTuneWords.clock(joint.gapSeconds)
            let cut = PlanTuneWords(copy: copy, locale: locale).around("superset.keepGap")
            // DECISION: the prototype draws this 0:30 plain; it gets the same dashed underline as every other time a
            // tap changes, so it can be found.
            PlanTimeLine(before: cut.before, time: time, after: cut.after, lineHeight: 1.2, color: BBColor.dim,
                         timeColor: BBColor.dim, underline: BBColor.dim, plainTime: true,
                         a11y: copy.text("plan.tune.gapA11y", time), id: "plan.workout.pairGap", inList: true, tap: step)
        } else {
            Button(action: step) {
                Text(verbatim: copy.text("superset.keepNoGap")).font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline))
                    .foregroundStyle(BBColor.dim).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(verbatim: copy.text("plan.tune.gapA11y", PlanTuneWords.clock(0))))
            .accessibilityIdentifier("plan.workout.pairGap")
        }
    }

    // MARK: Helpers

    private func dashes(_ color: Color) -> some View {
        Canvas { context, size in
            var p = Path(); p.move(to: CGPoint(x: 0, y: size.height / 2)); p.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 1.5]))
        }
        .frame(height: 1.5)
    }

    /// A List row keeps its keys `.borderless` (a styled key would take the whole row), so they cue their click here
    /// (TASK-031 allow-list): the swap is a choice, a time step a small key.
    private func click(choice: Bool) {
        if choice { effects.cue(.choiceTapped) } else { effects.cue(.smallKey) }
    }

    private func write(_ edit: () throws -> Void) {
        do { try edit(); changed() } catch { failed() }
    }
}

extension View {
    /// b34: a plan move's card (or the chain key) opens a TUNE IT sheet on a tap; the drag handle and the ✕ keep theirs.
    func planTuneTap(open: @escaping () -> Void) -> some View {
        modifier(PlanTuneTap(open: open))
    }
}

private struct PlanTuneTap: ViewModifier {
    let open: () -> Void
    @SoundFX private var effects
    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            // A List row's own tap, not a key style: it cues its click itself (TASK-031 allow-list).
            .onTapGesture { effects.cue(.choiceTapped); open() }
    }
}

/// b34: the workout list's rows — every move, and after a linked group's last move the group's line.
enum PlanListRow: Identifiable, Equatable {
    case move(index: Int, id: UUID)
    /// The line of the group whose last move is `after`.
    case pair(after: UUID)

    var id: String {
        switch self {
        case .move(_, let id): id.uuidString
        case .pair(let after): "pair-" + after.uuidString
        }
    }

    /// The moves in order, each group's line after its last move (`pairs`: those last moves).
    static func rows(_ moves: [UUID], pairs: Set<UUID>) -> [PlanListRow] {
        moves.enumerated().flatMap { index, id in
            pairs.contains(id) ? [.move(index: index, id: id), .pair(after: id)] : [PlanListRow.move(index: index, id: id)]
        }
    }

    /// A drag over the rows as offsets into the moves alone (`Array.move(fromOffsets:toOffset:)`); nil when no move
    /// was dragged.
    static func moveOffsets(_ from: IndexSet, _ to: Int, in rows: [PlanListRow]) -> (IndexSet, Int)? {
        func moveIndex(_ row: Int) -> Int? {
            guard rows.indices.contains(row), case .move(let index, _) = rows[row] else { return nil }
            return index
        }
        let moves = IndexSet(from.compactMap(moveIndex))
        guard !moves.isEmpty else { return nil }
        let target = rows.prefix(max(0, min(to, rows.count))).filter { if case .move = $0 { true } else { false } }.count
        return (moves, target)
    }
}
