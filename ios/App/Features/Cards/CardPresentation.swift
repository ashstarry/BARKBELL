// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import DesignSystem
import SwiftUI

/// Shared print used by the deck, binder and reward reveals (`.tcg`). Foil and rank are independent.
/// Give it a frame (or rely on `printRatio`); `starSize` follows the CSS (13, the pack's front card 16, the hero 19).
struct CardPrintView: View {
    let card: CardEngine.Card
    let star: Star?
    let foil: Bool
    var faceDown = false
    var printRatio: CGFloat? = 0.70
    var starSize: CGFloat = 13
    var padding: CGFloat = 3
    var shadow = CGSize(width: 4, height: 5)
    var showsStars = true
    @Environment(\.locale) private var locale

    var body: some View {
        Group {
            if faceDown {
                BBCardBack(shadow: shadow)
            } else {
                BBCardFrame(star.cardTier, isFoil: foil, padding: padding, shadow: shadow) {
                    CardArt(card: card)
                }
                .overlay(alignment: .topLeading) {
                    if let star, showsStars {
                        BBCardStars(star.rawValue, size: starSize)
                            .padding(.leading, starSize >= 19 ? 9 + 2.5 : 6 + 2.5)
                            .padding(.top, starSize >= 19 ? 9 + 2.5 : 6 + 2.5)
                    }
                }
            }
        }
        .modifier(OptionalAspect(ratio: printRatio))
        .accessibilityHidden(true)
    }
}

private struct OptionalAspect: ViewModifier {
    let ratio: CGFloat?
    func body(content: Content) -> some View {
        if let ratio { content.aspectRatio(ratio, contentMode: .fit) } else { content }
    }
}

/// The card's printed art, `object-fit: cover`, top-aligned like the CSS `img`.
struct CardArt: View {
    let card: CardEngine.Card
    @Environment(\.locale) private var locale
    var body: some View {
        GeometryReader { box in
            let art = Int(card.id).flatMap(CardArtwork.name(for:))
            ZStack(alignment: .bottomLeading) {
                Image(art ?? "card_back").resizable().scaledToFill()
                    .frame(width: box.size.width, height: box.size.height).clipped()
                if art == nil {
                    Text(verbatim: CardEffectFormatter(locale: locale).localized(card.name))
                        .font(BBFont.body).foregroundStyle(.white).padding(4).background(BBColor.ink)
                }
            }
        }
    }
}

extension Optional where Wrapped == Star {
    /// Frame material: bronze ★ (and unranked), silver ★★, holo gold ★★★.
    var cardTier: BBCardTier {
        switch self {
        case .three: return .holoGold
        case .two: return .silver
        default: return .bronze
        }
    }
}

extension CardEngine.Card {
    /// The effects' view of this card at a star level (presentation only).
    func fx(star: Star?, foil: Bool, intensity: Double = 1) -> BBCardFX {
        BBCardFX(rarity: rarity.fx, stars: star?.rawValue ?? 1, foil: foil, trait: trait.fx, intensity: intensity)
    }
}

extension Rarity {
    var fx: BBFXRarity {
        switch self {
        case .common: return .common
        case .rare: return .rare
        case .epic: return .epic
        case .legendary: return .legendary
        }
    }
}

extension CardEngine.Trait {
    var fx: BBFXTrait {
        switch self {
        case .leg: return .leg
        case .upper: return .upper
        case .cardio: return .cardio
        case .blitz: return .blitz
        case .pr: return .pr
        case .streak: return .streak
        }
    }
}

extension BBCardFX {
    /// The localized sound word for a landing (generic comic words only); nil for a quiet pop.
    /// Legendary keeps the mockup's KRAKOOM!; holo prints get KA-POW!.
    func soundWordKey(legendaryWord: String = "KRAKOOM!") -> String? {
        if level == .pop { return nil }
        if level == .breakout { return "KA-POW!" }
        switch rarity {
        case .common: return nil
        case .rare: return "BAM!"
        case .epic: return "WHAM!"
        case .legendary: return legendaryWord
        }
    }
}
