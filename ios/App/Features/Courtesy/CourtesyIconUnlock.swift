// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

// MARK: - TASK-014 Part C · an icon unlock

/// One small celebration when an earned icon unlocks: the "NEW ICON" sticker with the icon's name and what earned it,
/// the new icon large on a lime burst, one line from the coach, "Wear it" (switches the icon; iOS shows its own alert)
/// and "Later". A tap on the veil counts as "Later".
struct CourtesyIconUnlock: View {
    let icon: AppIconChoice
    let coachID: String
    let wear: () -> Void
    let later: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        ZStack {
            Color(bbRGB: 0x070709).opacity(0.8).ignoresSafeArea()
                .contentShape(Rectangle()).onTapGesture(perform: later)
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
        .accessibilityAction(.escape, later)
        .accessibilityIdentifier("courtesy.iconUnlock." + icon.rawValue)
    }

    /// The icon's name and what earned it ("On Fire · 30-day streak"); the rule alone is left out when it only
    /// repeats the name ("Perfect Month · A perfect month").
    private func detail(_ copy: TrainingCopy) -> String {
        let name = icon.name(copy)
        guard let rule = icon.rule(copy), !rule.lowercased().contains(name.lowercased()),
              !name.lowercased().contains(rule.lowercased()) else { return name }
        return name + " · " + rule
    }

    private func card(_ copy: TrainingCopy) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            BBBodySticker(title: Text(verbatim: copy.text("courtesy.icon.title")), detail: Text(verbatim: detail(copy)), angle: -3)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            ZStack {
                BBJaggedBurst(points: 18, seed: 11, depth: 0.22).fill(BBColor.lime)
                    .overlay(BBJaggedBurst(points: 18, seed: 11, depth: 0.22).stroke(BBColor.ink, lineWidth: 4))
                    .frame(width: 236, height: 196)
                BBAppIconTile(image: Image(icon.preview), fill: BBColor.ink, crop: CGRect(x: 0, y: 0, width: 1, height: 1),
                              on: false)
                    .frame(width: 140, height: 140)
                    .scaleEffect(1.0)
                    .background { RoundedRectangle(cornerRadius: 14).fill(Color.black).offset(x: 5, y: 6) }
                    .rotationEffect(.degrees(-4))
                    .accessibilityLabel(Text(verbatim: icon.name(copy)))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            BBChillBar(face: TrainingArt.coach(coachID, "avatar"), line: copy.text("courtesy.icon.line." + icon.rawValue))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("courtesy.icon.line")
            BBCareKeys(note: nil) {
                Button(action: wear) { Text(verbatim: copy.text("courtesy.icon.wear")) }
                    .buttonStyle(BBActionButtonStyle(arrow: nil))
                    .accessibilityIdentifier("courtesy.icon.wear")
            } secondary: {
                Button(action: later) { Text(verbatim: copy.text("courtesy.hint.later")) }
                    .buttonStyle(BBButtonStyle(ghost: .init(height: 48, fontSize: 17))).bbKeySound(.back)
                    .accessibilityIdentifier("courtesy.icon.later")
            }
        }
        .padding(16)
        .frame(maxWidth: 520)
        .bbBox(20, fill: BBColor.background, border: BBColor.ink, width: 3, shadow: CGSize(width: 6, height: 7), shadowColor: .black)
        .overlay { RoundedRectangle(cornerRadius: 20).inset(by: 3).strokeBorder(BBColor.line, lineWidth: 1.5).allowsHitTesting(false) }
    }
}
