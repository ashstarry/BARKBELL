// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import CardEngine
import DesignSystem

/// `.pack-sleeve` (`pack-sleeve.css`): the foil wrapper with the pack's first card printed on it. The print sits at
/// left 24 %, top 13.2 %, 52 % × 73.6 % (gold 24.1 / 13.7 / 51.8 / 72.7) inside the square, clipped to the slanted
/// label polygon on `#101014`, the portrait `object-fit: cover` scaled 1.2 from 50 % 30 %, with two thin white
/// highlight lines (151°). `torn` is `.opened`: the jagged polygon tears the top off the same foil.
///
/// `showsCount`: a workout pack that stopped short of three cards (docs/06 §5.3) wears a small paper sticker with its
/// count ("2 CARDS") across the bottom of the print, sized with the wrapper. Full packs carry no sticker.
struct RewardWrapper: View {
    let pack: CardPackPreview
    let card: Card?
    var torn = false
    var showsCount = false
    @Environment(\.locale) private var locale

    var body: some View {
        GeometryReader { geometry in
            let w = min(geometry.size.width, geometry.size.height)
            let gold = pack.type == .gold
            let print = gold ? CGRect(x: 0.241, y: 0.137, width: 0.518, height: 0.727) : CGRect(x: 0.24, y: 0.132, width: 0.52, height: 0.736)
            ZStack(alignment: .topLeading) {
                Image(gold ? "pack_gold" : "pack_standard").resizable().scaledToFit().frame(width: w, height: w)
                portrait
                    .frame(width: w * print.width, height: w * print.height)
                    .background(Color(bbRGB: 0x101014))
                    .overlay(highlights)
                    .clipShape(WrapperPrintEdge())
                    .offset(x: w * print.minX, y: w * print.minY)
                if pack.type == .advanced {
                    BBSpark().fill(BBColor.paper).frame(width: w * 0.12, height: w * 0.12).offset(x: w * 0.66, y: w * 0.08)
                }
                if showsCount && pack.cardCount < 3 {
                    countSticker(w).frame(width: w, height: w * 0.88, alignment: .bottom)
                }
            }
            .frame(width: w, height: w)
            .clipShape(TornTop(open: torn))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }

    @ViewBuilder private var portrait: some View {
        GeometryReader { box in
            if let id = Int(pack.firstCard.id), let art = CardArtwork.name(for: id) {
                Image(art).resizable().scaledToFill()
                    .frame(width: box.size.width, height: box.size.height).clipped()
                    .scaleEffect(1.2, anchor: UnitPoint(x: 0.5, y: 0.3))
            } else {
                ZStack {
                    BBCardBack()
                    if let card {
                        Text(verbatim: rewardName(card.name, locale)).font(BBFont.balloon).padding(2).background(BBColor.ink)
                    }
                }
            }
        }
    }

    // `.sticker` proportions at the wrapper's scale: Barlow 800 at 9 % of the width, .08em, ink border and drop.
    private func countSticker(_ w: CGFloat) -> some View {
        let size = max(8, w * 0.09)
        return Text(verbatim: rewardCardCount(pack.cardCount, locale))
            .font(BBFont.face(.barlow(800), size)).tracking(size * 0.08).textCase(.uppercase)
            .lineLimit(1).fixedSize()
            .dynamicTypeSize(.large)
            .foregroundStyle(BBColor.ink)
            .padding(.horizontal, size * 0.55).padding(.vertical, size * 0.22)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.25).fill(BBColor.ink).offset(x: size * 0.22, y: size * 0.22)
                    RoundedRectangle(cornerRadius: size * 0.25).fill(BBColor.paper)
                    RoundedRectangle(cornerRadius: size * 0.25).strokeBorder(BBColor.ink, lineWidth: max(1.2, size * 0.2))
                }
            }
            .rotationEffect(.degrees(-6))
    }

    /// `linear-gradient(151deg, transparent 1%, rgb(255 255 255 / 38%) 1% 2%, transparent 2% 87%, … / 22%) 87% 88%`.
    private var highlights: some View {
        LinearGradient(stops: [
            .init(color: .clear, location: 0.01), .init(color: .white.opacity(0.38), location: 0.01),
            .init(color: .white.opacity(0.38), location: 0.02), .init(color: .clear, location: 0.02),
            .init(color: .clear, location: 0.87), .init(color: .white.opacity(0.22), location: 0.87),
            .init(color: .white.opacity(0.22), location: 0.88), .init(color: .clear, location: 0.88),
        ], startPoint: UnitPoint(x: 0.26, y: 0.06), endPoint: UnitPoint(x: 0.74, y: 0.94))
        .allowsHitTesting(false)
    }
}

/// `--print-shape: polygon(0 3%, 88% 0, 100% 8%, 99% 96%, 10% 100%, 0 94%)`.
private struct WrapperPrintEdge: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            let outline: [(CGFloat, CGFloat)] = [(0,0.03),(0.88,0),(1,0.08),(0.99,0.96),(0.1,1),(0,0.94)]
            path.addLines(outline.map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) })
            path.closeSubpath()
        }
    }
}

/// `.pack-sleeve.opened`: the torn-off top (a full rectangle when closed).
private struct TornTop: Shape {
    let open: Bool
    func path(in rect: CGRect) -> Path {
        guard open else { return Path(rect) }
        let pts: [(CGFloat, CGFloat)] = [(0, 0.12), (0.2, 0.12), (0.24, 0.14), (0.29, 0.10), (0.35, 0.13), (0.40, 0.11), (0.46, 0.14),
                                         (0.54, 0.10), (0.59, 0.12), (0.65, 0.09), (0.72, 0.12), (0.79, 0.08), (1, 0.09), (1, 1), (0, 1)]
        var p = Path()
        p.addLines(pts.map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) })
        p.closeSubpath()
        return p
    }
}

struct RewardShelf: View {
    let packs: [CardPackPreview]
    let catalog: CardCatalog
    let starter: Bool
    let openOne: (CardPackPreview) -> Void
    let openAll: () -> Void
    let finish: () -> Void
    @Environment(\.locale) private var locale
    var body: some View {
        RewardPage(eyebrow: "THE CARD TABLE", title: starter ? "Your starter packs" : "Packs waiting", footer: {
            RewardAction(packs.isEmpty ? "Done" : "Rip open the packs", id: "reward.pack.tear",
                         action: packs.isEmpty ? finish : openAll)
                .bbKeySound(packs.isEmpty ? .big : .none)
        }) {
            // Cells hang from one top line: a two-line card name under one pack no longer pushes its neighbours out of line.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), alignment: .top)], spacing: 16) {
                ForEach(Array(packs.enumerated()), id: \.element.id) { index, pack in
                    let card = catalog[pack.firstCard.id]
                    Button { openOne(pack) } label: {
                        VStack(spacing: 2) {
                            // b22c (A): every pack pops in and floats; the next one to open (always the first: opened
                            // packs leave the shelf) thumps with a white flash, on any shelf.
                            RewardWrapper(pack: pack, card: card, showsCount: true)
                                .bbEagerPack(lead: index == 0, index: index)
                            Text(verbatim: card.map { rewardName($0.name, locale) } ?? rewardText("Mystery card", locale))
                                .font(BBFont.balloon).multilineTextAlignment(.center)
                                .lineLimit(2, reservesSpace: true)
                            Text(verbatim: rewardText(rewardPackType(pack.type), locale)).font(BBFont.font(.body, size: 15))
                                .foregroundStyle(BBColor.dim)
                        }.frame(maxWidth: .infinity).padding(5).contentShape(Rectangle())
                    // TASK-031: a pack's key opens it: the rip is its sound.
                    }.buttonStyle(BBPressStyle()).bbKeySound(.none).accessibilityValue(rewardCardCount(pack.cardCount, locale))
                    .accessibilityIdentifier("reward.shelf.pack.\(index)")
                }
            }
        }
    }
}
