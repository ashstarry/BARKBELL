// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// Pieces of the low-sleep care moment (`docs/05` §8.5, `docs/02` §5.24). No mockup: designed from `v2.css`
// classes (`.sticker`, `.btn`, `.btn.ghost`, `.interrupt .tap`).

/// `.sticker` in yellow: the small "25 % lighter today" tag (2.5 pt ink, 3 3 ink drop, Barlow 800 12 capitals,
/// tracking .08em, padding 3 9, −2°) with a crescent before the words.
public struct BBSleepTag: View {
    let text: Text
    public init(_ text: Text) { self.text = text }
    public var body: some View {
        BBStickerBox(fill: BBColor.yellow, angle: -2) {
            HStack(spacing: 5) {
                BBSettingsIcon(.moon, size: 13, stroke: 3)
                BBSticker.lettering(text, size: 12)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The care moment's keys over the coach: a short dark band (so the keys read over the art), the main `.btn`,
/// a quiet line under it (Barlow 700 14, white at .72) and an outlined second key.
public struct BBCareKeys<Primary: View, Secondary: View>: View {
    let note: Text?
    let primary: Primary
    let secondary: Secondary
    public init(note: Text?, @ViewBuilder primary: () -> Primary, @ViewBuilder secondary: () -> Secondary) {
        self.note = note; self.primary = primary(); self.secondary = secondary()
    }
    public var body: some View {
        VStack(spacing: 10) {
            primary
            if let note {
                note.font(BBFont.face(.barlow(700), 14, relativeTo: .footnote)).tracking(14 * 0.02)
                    .foregroundStyle(Color.white.opacity(0.72)).multilineTextAlignment(.center)
                    .padding(.top, -2)
            }
            secondary
        }
        .padding(.horizontal, 18).padding(.top, 40)
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) {
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: Color(bbRGB: 0x070709).opacity(0.9), location: 0.4),
                                   .init(color: Color(bbRGB: 0x070709).opacity(0.94), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.bottom, -80)
                .allowsHitTesting(false)
        }
    }
}
