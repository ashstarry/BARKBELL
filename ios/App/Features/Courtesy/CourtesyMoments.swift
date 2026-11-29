// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

// The courtesy moments as pure views (values in, closures out). Drawn like the app's other coach moments — the
// Rest Shield and the shield offer: `BBCoachInterrupt` with the coach's cut-out, one line, `BBCareKeys` at the
// bottom — but in the proud pose, because these are the good news. `CourtesyHost` picks one from the queue.

private func courtesyCopy(_ locale: Locale) -> TrainingCopy { TrainingCopy(locale: locale) }

// MARK: - B · the rating ask

/// "Rate BARKBELL" / "Not now": the coach in the proud pose, one line, two keys. Nothing is offered in return
/// (App Store rule). A tap on the veil counts as "Not now".
struct CourtesyRatingAsk: View {
    let coachID: String
    let rate: () -> Void
    let notNow: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = courtesyCopy(locale)
        BBCoachInterrupt(
            style: .speech, line: copy.text("courtesy.rate.line"),
            placement: BBInterruptPlacement(edge: .bottomTrailing, angle: 0),
            portraitFace: TrainingArt.headBounds(coachID, "proud"), onDismiss: notNow
        ) {
            TrainingArt.coach(coachID, "proud").scaledToFit()
        } actions: {
            BBCareKeys(note: nil) {
                Button(action: rate) { Text(verbatim: copy.text("courtesy.rate.yes")) }
                    .buttonStyle(BBActionButtonStyle(arrow: nil))
                    .accessibilityIdentifier("courtesy.rate.yes")
            } secondary: {
                Button(action: notNow) { Text(verbatim: copy.text("courtesy.rate.no")) }
                    .buttonStyle(BBButtonStyle(ghost: .init(height: 48, fontSize: 17))).bbKeySound(.back)
                    .accessibilityIdentifier("courtesy.rate.no")
            }
        }
        .accessibilityIdentifier("courtesy.rating")
    }
}

// MARK: - C · what's new

/// One comic card after an update: the "NEW IN 0.2" sticker, at most three numbered lines, the coach's face in the
/// corner, and "Got it".
struct CourtesyWhatsNewCard: View {
    let coachID: String
    let version: String
    let lines: [String]
    let done: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = courtesyCopy(locale)
        ZStack {
            Color(bbRGB: 0x070709).opacity(0.78).ignoresSafeArea()
                .contentShape(Rectangle()).onTapGesture(perform: done)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                Spacer(minLength: 24)
                card(copy)
                Spacer(minLength: 24)
            }
            .padding(.horizontal, 18)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, done)
        .accessibilityIdentifier("courtesy.whatsNew")
    }

    private func card(_ copy: TrainingCopy) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                BBBodySticker(title: Text(verbatim: copy.text("courtesy.whatsnew.title", version)),
                              detail: Text(verbatim: copy.text("courtesy.whatsnew.detail")), angle: -3)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                face
            }
            ScrollView {
                CourtesySteps(steps: lines)
            }
            .scrollBounceBehavior(.basedOnSize)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("courtesy.whatsNew.lines")
            Button(action: done) { Text(verbatim: copy.text("courtesy.whatsnew.ok")) }
                .buttonStyle(BBActionButtonStyle(height: 56, fontSize: 22, arrow: nil))
                .accessibilityIdentifier("courtesy.whatsNew.ok")
        }
        .padding(16)
        .frame(maxWidth: 520)
        .bbBox(20, fill: BBColor.background, border: BBColor.ink, width: 3, shadow: CGSize(width: 6, height: 7), shadowColor: .black)
        .overlay { RoundedRectangle(cornerRadius: 20).inset(by: 3).strokeBorder(BBColor.line, lineWidth: 1.5).allowsHitTesting(false) }
    }

    private var face: some View {
        TrainingArt.coach(coachID, "avatar").scaledToFill().frame(width: 52, height: 52).clipShape(Circle())
            .frame(width: 58, height: 58).background(Circle().fill(BBColor.lime))
            .overlay { Circle().strokeBorder(BBColor.ink, lineWidth: 3) }
            .background { Circle().fill(Color.black).offset(x: 3, y: 4) }
            .rotationEffect(.degrees(4))
            .accessibilityHidden(true)
    }
}

// MARK: - D · milestones

/// A small celebration: the coach in the proud pose bursting in over a lime impact, the number lettered big in the
/// top corner, one line, "Share" and "Nice".
struct CourtesyMilestoneMoment: View {
    let milestone: CourtesyMilestone
    let coachID: String
    let share: () -> Void
    let done: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = courtesyCopy(locale)
        let key = "courtesy.milestone." + milestone.rawValue
        BBCoachInterrupt(
            style: .speech, line: copy.text(key + ".line"), record: true, sound: copy.text(key + ".word"),
            placement: BBInterruptPlacement(edge: .bottomTrailing, angle: 0),
            portraitFace: TrainingArt.headBounds(coachID, "proud"), onDismiss: done
        ) {
            ZStack {
                BBJaggedBurst(points: 16, seed: 7, depth: 0.24).fill(BBColor.lime)
                    .overlay(BBJaggedBurst(points: 16, seed: 7, depth: 0.24).stroke(BBColor.ink, lineWidth: 4))
                    .scaleEffect(1.02).offset(x: -18, y: 8)
                TrainingArt.coach(coachID, "proud").scaledToFit()
            }
        } actions: {
            BBCareKeys(note: nil) {
                Button(action: share) { Text(verbatim: copy.text("courtesy.milestone.share")) }
                    .buttonStyle(BBActionButtonStyle(arrow: nil))
                    .accessibilityIdentifier("courtesy.milestone.share")
            } secondary: {
                Button(action: done) { Text(verbatim: copy.text("courtesy.milestone.nice")) }
                    .buttonStyle(BBButtonStyle(ghost: .init(height: 48, fontSize: 17))).bbKeySound(.back)
                    .accessibilityIdentifier("courtesy.milestone.nice")
            }
        }
        .accessibilityIdentifier("courtesy.milestone." + milestone.rawValue)
    }
}

// MARK: - F · hints

/// A one-time hint as the coach's balloon (the face and the paper balloon of the chill coach bar) with the key that
/// goes there and "Later". It floats over the bottom of the Train tab; nothing is dimmed.
struct CourtesyHintBalloon: View {
    let hint: CourtesyHint
    let coachID: String
    let go: () -> Void
    let later: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = courtesyCopy(locale)
        let key = "courtesy.hint." + hint.rawValue
        VStack(alignment: .trailing, spacing: 10) {
            BBChillBar(face: TrainingArt.coach(coachID, "avatar"), line: copy.text(key))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("courtesy.hint.line")
            HStack(spacing: 10) {
                Button(action: later) { Text(verbatim: copy.text("courtesy.hint.later")) }
                    .buttonStyle(BBButtonStyle(ghost: .init(height: 42, fontSize: 16, expands: false))).bbKeySound(.back)
                    .accessibilityIdentifier("courtesy.hint.later")
                Button(action: go) { Text(verbatim: copy.text(key + ".go")).lineLimit(1).minimumScaleFactor(0.7) }
                    .buttonStyle(BBActionButtonStyle(height: 46, fontSize: 19, radius: 14, drop: 5, arrow: nil))
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("courtesy.hint.go")
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 14)
        .background {
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: Color(bbRGB: 0x070709).opacity(0.86), location: 0.3),
                                   .init(color: Color(bbRGB: 0x070709).opacity(0.94), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.top, -30)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("courtesy.hint." + hint.rawValue)
    }
}
