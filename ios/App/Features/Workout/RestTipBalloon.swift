// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// A tip on screen: which one, and whether its key has been tapped (the lime confirming line).
struct RestTipShowing: Equatable {
    let tip: RestTip
    var done = false
    /// When it appeared, and whether it has been counted as shown (`RestTips.counts`).
    var since = Date.distantPast
    var counted = false
    /// Changes each time a tip appears, so its timers start afresh.
    let id = UUID()
}

/// TASK-036, `b16_rest_tips.html`: the coach's small dashed balloon in the logger's strip, grown to two lines and as
/// wide as the room up to the card slots, a yellow "TIP" marker on its top-left corner, and at most one small lime key
/// at its right end. Tapped (outside the key) it goes. After its key the balloon turns lime with one confirming line.
/// Pure: the logger and `LoggerFixture` both draw it.
struct RestTipBalloon: View {
    let coach: String
    let text: String
    /// The key's label (nil: no key).
    var key: String? = nil
    /// The confirming line after the key (lime, no tag, no key).
    var done = false
    var tapKey: () -> Void = {}
    var dismiss: () -> Void = {}
    @Environment(\.locale) private var locale

    /// `.tip`: 1.6 pt dashed `#8F90A0` (lime once done) on `#0C0C10`, radius 16.
    private var edge: Color { done ? BBColor.lime : Color(bbRGB: 0x8F90A0) }
    private static let fill = Color(bbRGB: 0x0C0C10)
    private static let dash = StrokeStyle(lineWidth: 1.6, dash: [4.5, 3])
    /// The card slots' column at the right of the strip (3 × 25 pt and two 5 pt gaps, the page's 16 pt margin and
    /// 5 pt of air), less the 12 pt the logger already keeps around its coach row.
    static let slotsReserve: CGFloat = 3 * 25 + 2 * 5 + 16 + 5 - 12

    /// It slides in from the coach's side; Reduce Motion: a fade only. It always leaves with a fade.
    static func transition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity
            : .asymmetric(insertion: .offset(x: -28).combined(with: .opacity), removal: .opacity)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
          // The coach's face, as on the banter row (`LoggerCoachBubble`), level with a two-line balloon's middle.
          TrainingArt.coach(coach, "avatar").scaledToFill().frame(width: 30, height: 30)
            .background(BBColor.lime).clipShape(Circle())
            .overlay { Circle().strokeBorder(BBColor.ink, lineWidth: 2) }
            .padding(.top, 8)
            .accessibilityHidden(true)
          balloon
        }
        .padding(.trailing, Self.slotsReserve)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static let leading: CGFloat = 14.5 * 0.18 - 2

    @ViewBuilder private var words: some View {
        let wrapped = Text(verbatim: text).lineSpacing(Self.leading).fixedSize(horizontal: false, vertical: true)
        if let (first, second) = Self.halves(text) {
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: Self.leading) {
                    Text(verbatim: first).fixedSize()
                    Text(verbatim: second).fixedSize()
                }
                wrapped
            }
        } else {
            wrapped
        }
    }

    /// The line split at the sentence end that leaves the two halves closest in length (nil: one sentence, or a
    /// first sentence too short to stand as a line, like "Done.", which reads better wrapped).
    static func halves(_ text: String) -> (String, String)? {
        let chars = Array(text)
        var best: (Int, Int)?
        for i in chars.indices.dropLast() where ".?!".contains(chars[i]) && chars[i + 1] == " " && i >= 9 {
            let longer = max(i + 1, chars.count - i - 2)
            if best == nil || longer < best!.1 { best = (i, longer) }
        }
        guard let (i, _) = best else { return nil }
        return (String(chars[...i]), String(chars[(i + 2)...]))
    }

    private var balloon: some View {
        HStack(spacing: 8) {
            // `.tip .txt`: Barlow Condensed 600 14.5 / 1.18, `#F4F4F6` (lime once done). As the mock-up sets it, one
            // sentence a line when they fit; otherwise the words wrap.
            words
                .font(BBFont.face(.barlow(600), 14.5, relativeTo: .subheadline)).tracking(0.145)
                .foregroundStyle(done ? BBColor.lime : Color(bbRGB: 0xF4F4F6))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: text))
                .accessibilityIdentifier(done ? "logger.tip.done" : "logger.tip.text")
            if let key, !done {
                Button(action: tapKey) {
                    // `.tip .key`: lime, radius 9, padding 7 9 6, Anton 13 (.04em), 0 2.5 0 black.
                    Text(verbatim: key)
                        .font(BBFont.face(.anton, 13, relativeTo: .subheadline)).tracking(0.52)
                        .foregroundStyle(BBColor.ink).lineLimit(1).fixedSize()
                        .padding(.top, 7).padding(.horizontal, 9).padding(.bottom, 6)
                        .background {
                            RoundedRectangle(cornerRadius: 9).fill(Color.black).offset(y: 2.5)
                            RoundedRectangle(cornerRadius: 9).fill(BBColor.lime)
                        }
                        .bbHitArea(width: 44, height: 40)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                .accessibilityIdentifier("logger.tip.key")
            }
        }
        .padding(.top, 6).padding(.leading, 12).padding(.bottom, 6).padding(.trailing, 8)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16).fill(Self.fill)
            RoundedRectangle(cornerRadius: 16).strokeBorder(edge, style: Self.dash)
        }
        // `.tip::before`: a 10 pt square turned 45° at left −6, top 15, its outer two edges dashed: the pointer to the face.
        .overlay(alignment: .topLeading) {
            TipPointer(edge: edge, fill: Self.fill).frame(width: 15, height: 15).offset(x: -8.1, y: 12.9)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .overlay(alignment: .topLeading) {
            if !done {
                // `.tip .tag`: `#FFD60A`, ink Barlow Condensed 800 10 / 14 (.1em), padding 0 6, radius 2, −3°, left 12 top −9.
                Text(verbatim: WorkoutCopy.text("tip.tag", locale))
                    .font(BBFont.face(.barlow(800), 10, relativeTo: .caption2)).tracking(1)
                    .foregroundStyle(Self.fill).lineLimit(1).fixedSize()
                    .frame(minHeight: 14).padding(.horizontal, 6)
                    .background(RoundedRectangle(cornerRadius: 2).fill(Color(bbRGB: 0xFFD60A)))
                    .rotationEffect(.degrees(-3))
                    .offset(x: 12, y: -9)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: dismiss)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text(verbatim: WorkoutCopy.text("Close", locale)), dismiss)
        .accessibilityIdentifier("logger.tip")
    }
}

/// The pointer: a diamond (fill) with its left two edges dashed; its right half covers the balloon's own edge.
private struct TipPointer: View {
    let edge: Color
    let fill: Color
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            var diamond = Path()
            diamond.move(to: CGPoint(x: w / 2, y: 0))
            diamond.addLine(to: CGPoint(x: w, y: h / 2))
            diamond.addLine(to: CGPoint(x: w / 2, y: h))
            diamond.addLine(to: CGPoint(x: 0, y: h / 2))
            diamond.closeSubpath()
            context.fill(diamond, with: .color(fill))
            var outer = Path()
            outer.move(to: CGPoint(x: w / 2, y: 0))
            outer.addLine(to: CGPoint(x: 0, y: h / 2))
            outer.addLine(to: CGPoint(x: w / 2, y: h))
            context.stroke(outer, with: .color(edge), style: StrokeStyle(lineWidth: 1.6, dash: [3, 2.5]))
        }
    }
}

/// The widget tip's key (Apple gives no way to add a widget for the user): three steps on the logger's paper.
struct RestTipWidgetHowTo: View {
    let close: () -> Void
    @Environment(\.locale) private var locale
    @State private var height: CGFloat = 0

    private func copy(_ key: String) -> String { WorkoutCopy.text(key, locale) }

    var body: some View {
        LoggerPaperSheet(height: $height) {
            BBSwapTitle(copy("tip.widget.howto.title")).padding(.top, 6).padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(1...3, id: \.self) { n in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: "\(n)").font(BBFont.face(.anton, 22, relativeTo: .title3)).frame(minWidth: 18)
                        Text(verbatim: copy("tip.widget.howto.\(n)"))
                            .font(BBFont.face(.barlow(700), 18, relativeTo: .body))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(BBColor.ink)
                    .accessibilityElement(children: .combine)
                }
            }
            Button(action: close) { Text(verbatim: copy("tip.widget.howto.done")) }
                .buttonStyle(BBActionButtonStyle(height: 54, arrow: nil)).bbKeySound(.big)
                .padding(.top, 22)
                .accessibilityIdentifier("logger.tip.widget.done")
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("logger.tip.widget")
    }
}
