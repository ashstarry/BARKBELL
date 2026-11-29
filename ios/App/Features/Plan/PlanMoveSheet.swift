// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// The session card's MOVE DAY key, for those who do not drag: a paper sheet in the swap sheet's language (designed,
/// no mockup). TASK-026: it lists all seven days of the week in order — the days this session may go to
/// (`PlanWeekDay.targets`: a free day, or a day whose session it swaps with) as tappable rows, every other day dimmed
/// with its reason (`DayLedger.moveRefusal`) — and under the title one line that says what is left when fewer than
/// three days are. One tap moves it (`TrainingStore.moveSession(from:to:)`).
struct PlanMoveSheet: View {
    let session: String
    let targets: [PlanModel.Target]
    let pick: (Int) -> Void
    let preview: () -> Void
    @Environment(\.locale) private var locale
    @State private var height: CGFloat = 0

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }
    private var open: [PlanModel.Target] { targets.filter(\.open) }

    /// The line under the title: what is left this week when fewer than three days are, else the general note.
    private var summary: String {
        switch open.count {
        case 0: copy.text("plan.move.left.none")
        case 1: copy.text("plan.move.left.one", open[0].weekday)
        case 2: copy.text("plan.move.left.two", open[0].weekday, open[1].weekday)
        default: copy.text("plan.move.note")
        }
    }

    /// A day it may not go to: dashed, dimmed, its reason on the right; not a button.
    private func closedRow(_ target: PlanModel.Target) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: target.title).font(BBFont.face(.barlow(700), 18, relativeTo: .body))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: target.detail).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(0.8)
                .textCase(.uppercase).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(BBColor.paperCaption)
        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 38)
        .bbBox(6, fill: .clear, border: BBColor.ink.opacity(0.35), width: 1.5, dash: [4, 3])
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plan.move.closed." + String(target.day))
    }

    var body: some View {
        LoggerPaperSheet(height: $height) {
            BBLiftLabel(Text(verbatim: session), glyph: .swap)
            BBSwapTitle(copy.text("plan.move.title")).padding(.top, 6).padding(.bottom, 4)
            Text(verbatim: summary)
                .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline))
                .foregroundStyle(open.count < 3 ? BBColor.ink : BBColor.paperCaption)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 12)
                .accessibilityIdentifier("plan.move.summary")
            VStack(spacing: 6) {
                ForEach(targets) { target in
                    if target.open {
                        Button { pick(target.day) } label: {
                            BBSwapRow(Text(verbatim: target.title), leading: { EmptyView() }) {
                                Text(verbatim: target.detail)
                                    .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline))
                                    .foregroundStyle(BBColor.paperCaption).multilineTextAlignment(.trailing)
                                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("plan.move.target." + String(target.day))
                    } else {
                        closedRow(target)
                    }
                }
            }
            Button(action: preview) {
                // `.drawer .hd a` on paper: Barlow 800 14, .1em, ink, a 2 pt ink underline.
                Text(verbatim: copy.text("Workout preview").uppercased(with: locale))
                    .font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(1.4)
                    .foregroundStyle(BBColor.ink)
                    .overlay(alignment: .bottom) { Rectangle().fill(BBColor.ink).frame(height: 2).offset(y: 2) }
            }
            .buttonStyle(BBPressStyle())
            .frame(minHeight: 44)
            .padding(.top, 10)
            .accessibilityIdentifier("plan.move.preview")
        }
        .accessibilityIdentifier("plan.move")
    }
}
