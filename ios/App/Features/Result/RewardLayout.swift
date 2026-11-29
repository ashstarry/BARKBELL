// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import CardEngine
import DesignSystem

/// Format in the language selected inside the app, including when it differs from the device.
func rewardText(_ key: String, _ locale: Locale, _ values: CVarArg...) -> String {
    let code = locale.language.languageCode?.identifier == "es" ? "es" : "en"
    let bundle = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    let copy = bundle.localizedString(forKey: key, value: key, table: nil)
    return values.isEmpty ? copy : String(format: copy, locale: locale, arguments: values)
}

func rewardName(_ name: CardText, _ locale: Locale) -> String {
    locale.language.languageCode?.identifier == "es" ? name.es : name.en
}

func rewardNumber(_ number: Double, _ locale: Locale, decimals: Int = 0) -> String {
    TrainingNumber.format(number, decimals: decimals)
}

struct RewardAction: View {
    let title: String
    let id: String
    let action: () -> Void
    @Environment(\.locale) private var locale
    init(_ title: String, id: String, action: @escaping () -> Void) {
        self.title = title; self.id = id; self.action = action
    }
    var body: some View {
        BBPrimaryButton(text: Text(verbatim: rewardText(title, locale)), action: action).accessibilityIdentifier(id)
    }
}

struct RewardPage<Content: View, Footer: View>: View {
    var beat: Int? = nil
    var eyebrow: String? = nil
    let title: String
    var accentAfterFirstSentence = false
    var contentSpacing: CGFloat = 14
    @ViewBuilder var footer: () -> Footer
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: contentSpacing) {
                RewardHeading(beat: beat, eyebrow: eyebrow, title: title,
                              accentAfterFirstSentence: accentAfterFirstSentence, spacing: contentSpacing)
                content()
            }
            .padding(.horizontal, 16).frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer().padding(.horizontal, 16).padding(.vertical, 9).frame(maxWidth: 620)
                .frame(maxWidth: .infinity).background(BBColor.background)
        }
    }
}

struct RewardHeading: View {
    let beat: Int?
    let eyebrow: String?
    let title: String
    let accentAfterFirstSentence: Bool
    var spacing: CGFloat = 14
    @Environment(\.locale) private var locale
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            HStack(spacing: 4) {
                if let beat {
                    ForEach(1...3, id: \.self) { n in
                        Capsule().fill(n <= beat ? BBColor.lime : BBColor.line).frame(width: n == beat ? 34 : 21, height: 6)
                    }
                }
                Spacer()
                if let eyebrow { Text(verbatim: rewardText(eyebrow, locale)).font(BBFont.font(.body, size: 14)).tracking(1.3) }
            }
            // The close key (40 pt wide) lies over this row's right end: stop 48 pt early so the eyebrow is never under it.
            .padding(.trailing, 48).frame(minHeight: 34)
            Text(headline).font(BBFont.font(.display, size: 38, relativeTo: .largeTitle))
                .textCase(.uppercase).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }
    private var headline: AttributedString {
        var text = AttributedString(rewardText(title, locale))
        if accentAfterFirstSentence, let separator = text.range(of: ". ") {
            text[separator.upperBound..<text.endIndex].foregroundColor = BBColor.lime
        }
        return text
    }

}

/// "1 card" / "2 cards" — how many cards a pack holds (a workout pack holds 1–3 since docs/06 §5.3 v1.1).
func rewardCardCount(_ count: Int, _ locale: Locale) -> String {
    count == 1 ? rewardText("1 card", locale) : rewardText("%@ cards", locale, String(count))
}

func rewardPackType(_ type: PackType) -> String {
    switch type { case .standard: "Standard pack"; case .advanced: "Advanced pack"; case .gold: "Gold pack" }
}

func rewardRarity(_ rarity: Rarity) -> String {
    switch rarity { case .common: "Common"; case .rare: "Rare"; case .epic: "Epic"; case .legendary: "Legendary" }
}

/// The result flow's close key: the prototypes' icon button (40 × 40, card fill, 2 pt `#292934`, `#CFD0D8` ✕), 16 pt
/// from the right under the status bar. Beats captions and the pack count end 46 pt early to leave it room.
struct ResultCloseKey: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { BBIconButtonFace(.xmark, width: 40, height: 40) }
            .buttonStyle(BBPressStyle()).bbKeySound(.back)
            .padding(.trailing, 16)
            .accessibilityLabel("Close").accessibilityIdentifier("reward.close")
    }
}
