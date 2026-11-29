// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import DesignSystem
import SwiftUI

/// `.fx` chip for one printed effect (blue points, lime boost, yellow multiplier).
struct CardEffectChip: View {
    let effect: Effect
    @Environment(\.locale) private var locale

    private var kind: BBEffectChip.Kind {
        switch effect.kind {
        case .flat, .baseFraction, .cardioFraction: .points
        case .add: .boost
        case .times: .times
        case .extraPack, .upgradePack: .pack
        }
    }
    var body: some View {
        BBEffectChip(Text(verbatim: CardEffectFormatter(locale: locale).chip(for: effect)), kind: kind)
    }
}

struct CardBinderGrid: View {
    let cards: [CardEngine.Card]
    let collection: CardCollection
    var preview = false
    let select: (CardEngine.Card) -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 11, alignment: .top), count: size.isAccessibilitySize ? 2 : 3), alignment: .leading, spacing: 20) {
            ForEach(cards) { card in
                let p = collection.progress(card.id)
                Button { select(card) } label: {
                    CardsTile(tile: .init(card: card, star: p.star, copies: p.copies, foil: p.foilUnlocked, wish: collection.wishID == card.id))
                }.buttonStyle(BBPressStyle())
                // The tile is its own accessibility element; merge it into the button so the button keeps its
                // trait, action and identifier (UI tests look the tile up as a button).
                .accessibilityElement(children: .combine).accessibilityIdentifier("binderCard\(card.id)")
            }
        }
    }
}
