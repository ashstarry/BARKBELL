// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import DesignSystem
import SwiftUI

/// The single-card showcase: the card slapped onto a wall of old posters inside a comic panel, with the reveal
/// effects for its rarity, stars and foil (docs/02 §5.26). A tap skips to the settled state.
struct CardShowcase: View {
    let card: CardEngine.Card
    let star: Star?
    let foil: Bool
    var height: CGFloat = 430
    var frozen: Double? = nil
    var trigger = 0
    @Environment(\.locale) private var locale

    var body: some View {
        let owned = star != nil
        let fx = card.fx(star: star, foil: foil)
        let size = CGSize(width: 190, height: 268)
        BBCardStage(fx: owned ? fx : BBCardFX(rarity: .common, trait: fx.trait), trigger: trigger, frozen: frozen, cardSize: size,
                    wall: true,
                    stamp: owned ? Text(verbatim: fx.level == .breakout
                                        ? String(repeating: "★", count: star?.rawValue ?? 1)
                                        : rewardText(rewardRarity(card.rarity), locale)) : nil,
                    word: owned ? fx.soundWordKey(legendaryWord: "KA-POW!").map { Text(LocalizedStringKey($0)) } : nil) {
            if owned {
                CardPrintView(card: card, star: star, foil: foil, printRatio: nil, starSize: 16,
                              padding: star == .three ? 5 : 3, shadow: CGSize(width: 7, height: 8))
            } else {
                BBCardBack(locked: true)
            }
        }
        .frame(height: height)
        .clipped()
        .accessibilityHidden(true)
    }
}

struct CardDetailView: View {
    /// The one thing this card can do from where it was opened (swap it out of a deck slot, use it in the slot being
    /// filled): a key pinned to the bottom edge. Opened from the binder there is none.
    struct Action {
        let title: LocalizedStringKey
        let id: String
        let run: () -> Void
    }
    let card: CardEngine.Card
    var action: Action?
    @Environment(CardStore.self) private var store
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false
    private var formatter: CardEffectFormatter { .init(locale: locale) }

    var body: some View {
        let progress = store.collection.progress(card.id)
        let wished = store.collection.wishID == card.id
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                CardShowcase(card: card, star: progress.star, foil: progress.foilUnlocked)
                    .padding(.horizontal, -16)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: formatter.localized(card.name)).font(BBFont.face(.anton, 34, relativeTo: .largeTitle))
                        .tracking(bbTracking(0.02, 34)).textCase(.uppercase).accessibilityAddTraits(.isHeader)
                    Text(verbatim: [formatter.rarity(card.rarity), formatter.trait(card.trait), "#" + card.id].joined(separator: " · "))
                        .font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(bbTracking(0.12, 14))
                        .textCase(.uppercase).foregroundStyle(BBColor.lime)
                }
                if progress.star == nil {
                    Text(verbatim: formatter.dropHint(card.trait)).font(BBFont.face(.barlow(700), 17)).foregroundStyle(BBColor.soft)
                }
                Text(verbatim: formatter.localized(card.flavour)).font(BBFont.face(.typewriter, 16)).foregroundStyle(BBColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 12 + 3).padding(.horizontal, 14 + 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onbPaper(radius: 14, dots: true)
                    .rotationEffect(.degrees(-0.7))
                Button {
                    do { try store.setWish(wished ? nil : card.id) } catch { failed = true }
                } label: {
                    HStack(spacing: 8) {
                        BBWishPin().scaleEffect(0.85)
                        Text(wished ? "Unpin wish card" : "Pin wish card")
                    }
                }
                // One lime key per page: with a pinned action below, the wish key stays an outline.
                .buttonStyle(BBButtonStyle(ghost: .init(height: 48, fontSize: 16, lit: !wished && action == nil))).bbKeySound(.choice)
                .accessibilityIdentifier("wishCard\(card.id)")
                if wished {
                    Text(verbatim: formatter.text("Packs toward your guaranteed copy: %@/%@", String(store.collection.misses), String(card.rarity.pityLimit)))
                        .font(BBFont.face(.barlow(700), 15)).foregroundStyle(BBColor.dim)
                }
                ForEach(Star.allCases, id: \.rawValue) { star in
                    let current = star == progress.star
                    VStack(alignment: .leading, spacing: 8) {
                        BBCardStars(star.rawValue, size: 13)
                            .accessibilityLabel(Text(verbatim: formatter.text("Stars: %@", String(star.rawValue))))
                        ForEach(Array(card.effects(at: star).enumerated()), id: \.offset) { _, effect in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                CardEffectChip(effect: effect)
                                Text(verbatim: formatter.description(of: effect)).font(BBFont.face(.barlow(600), 16))
                                    .foregroundStyle(BBColor.soft).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(12 + 1.5).frame(maxWidth: .infinity, alignment: .leading)
                    .bbBox(16, fill: BBColor.card, border: current ? BBColor.lime : BBColor.line, width: current ? 2 : 1.5)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 30)
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: { BBIconButtonFace(.xmark, width: 40, height: 40) }
                .buttonStyle(BBPressStyle()).bbKeySound(.back).padding(.top, 10).padding(.trailing, 16)
                .accessibilityLabel("Close")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let action {
                Button(action.title, action: action.run)
                    .buttonStyle(BBButtonStyle(.primary)).bbKeySound(.choice)
                    .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
                    .background(BBColor.background)
                    .accessibilityIdentifier(action.id)
            }
        }
        .background(BBColor.background.ignoresSafeArea())
        .foregroundStyle(BBColor.text)
        .presentationDragIndicator(.visible)
        .alert("Couldn’t save your wish", isPresented: $failed) { Button("Close") {} }
    }
}
