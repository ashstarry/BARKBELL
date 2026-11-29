// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG
import SwiftUI

private extension View {
    func specimen(_ title: String, height: CGFloat = 180) -> some View {
        padding(20).frame(width: 380, height: height)
            .foregroundStyle(BBColor.text).background(BBColor.background)
            .preferredColorScheme(.dark).previewLayout(.sizeThatFits)
            .previewDisplayName(title)
    }
}

private struct ControlPreviews: PreviewProvider {
    static var previews: some View {
        Group {
            BBPrimaryButton(text: galleryText("gallery.start")) {}.specimen("Primary action")
            BBActionFace(style: BBActionButtonStyle(arrow: nil), pressed: true, label: galleryText("gallery.start")).specimen("Primary · pressed")
            BBPrimaryButton(text: galleryText("gallery.start")) {}.disabled(true).specimen("Primary · disabled")
            BBOutlinedButton(text: galleryText("gallery.reset")) {}.specimen("Outlined action")
            BBGhostFace(size: .init(), pressed: true, label: galleryText("gallery.reset")).specimen("Outlined · pressed")
            BBOutlinedButton(text: galleryText("gallery.reset")) {}.disabled(true).specimen("Outlined · disabled")
            HStack {
                BBSelectionChip(text: galleryText("gallery.chill"), isSelected: true) {}
                BBSelectionChip(text: galleryText("gallery.drill"), isSelected: false) {}
            }.specimen("Single-select chips")
        }
    }
}

private struct BalloonPreviews: PreviewProvider {
    static var previews: some View {
        Group {
            BBSpeechBalloon(text: galleryText("gallery.move")).specimen("Speech")
            BBSpeechBalloon(text: galleryText("gallery.care"), style: .care, tail: .leading).specimen("Care")
            BBSpeechBalloon(text: galleryText("gallery.mutter"), style: .mutter).specimen("Mutter")
            BBSpeechBalloon(text: galleryText("gallery.rest"), style: .shout).specimen("Shout", height: 240)
            VStack {
                ForEach(BBBalloonTail.allCases, id: \.self) { tail in
                    BBSpeechBalloon(text: galleryText("tail." + String(describing: tail)), tail: tail)
                }
            }.specimen("Pointer positions", height: 520)
            BBBurst { galleryText("gallery.pack") }.specimen("Burst and hard shadow")
            BBBurstShape().fill(BBColor.yellow).specimen("Burst outline")
            BBSoundWord(galleryText("gallery.clang")).specimen("Sound word")
        }
    }
}

private struct PaperAndDataPreviews: PreviewProvider {
    static var previews: some View {
        Group {
            BBPaperNote { galleryText("gallery.rerack") }.specimen("Taped paper")
            BBSticker(galleryText("gallery.pack")).specimen("Sticker")
            BBStamp(galleryText("gallery.sealed"), ink: BBColor.paper).specimen("Stamp")
            BBStatTile(label: galleryText("gallery.time"), value: Text(verbatim: "24"), unit: galleryText("gallery.minutes"))
                .specimen("Stat tile")
            VStack(spacing: 12) {
                ForEach([0, 2, 5], id: \.self) { steps in
                    BBProgressPips(completed: steps, total: 5, label: galleryText("gallery.progress"))
                }
            }.specimen("Progress pips")
            HStack(spacing: 8) {
                ForEach([true, false], id: \.self) { active in
                    BBCardPip(isActive: active, label: galleryText(active ? "gallery.live" : "gallery.wait")) {
                        CardSample(tier: .bronze)
                    }
                }
            }.specimen("Deck card pip")
        }
    }
}

private struct SleevePreviews: PreviewProvider {
    static func sleeve(_ tier: BBCardTier, _ foil: Bool, _ label: String) -> some View {
        BBCardFrame(tier, isFoil: foil) { CardSample(tier: tier) }
            .aspectRatio(0.7, contentMode: .fit).specimen(label, height: 280)
    }
    static var previews: some View {
        Group {
            sleeve(.bronze, false, "Bronze")
            sleeve(.silver, false, "Silver")
            sleeve(.holoGold, false, "Holo gold")
            sleeve(.bronze, true, "Bronze · foil")
            sleeve(.silver, true, "Silver · foil")
            sleeve(.holoGold, true, "Holo gold · foil")
            sleeve(.holoGold, true, "Static foil · Reduce Motion").environment(\.galleryReduceMotion, true)
        }
    }
}

private struct MotionDemo: View {
    enum Effect { case punch, shake, score }
    let effect: Effect
    @State private var token = 0

    var body: some View {
        VStack(spacing: 20) {
            switch effect {
            case .punch: BBSticker(galleryText("gallery.pack")).bbPunchIn().id(token)
            case .shake: BBSoundWord(galleryText("gallery.clang")).bbShake(trigger: token)
            case .score: BBCountUp(token)
            }
            BBOutlinedButton(text: galleryText("gallery.score")) { token += 100 }
        }
    }
}

private struct MotionAndTabPreviews: PreviewProvider {
    static var previews: some View {
        Group {
            BBTabBar(selection: .constant(.train), label: { galleryText("tab." + $0.rawValue) }).specimen("Five tabs")
            HStack {
                ForEach(BBTab.allCases) { tab in BBTabIcon(tab).frame(width: 40, height: 40) }
            }.specimen("Tab glyphs")
            MotionDemo(effect: .punch).specimen("Punch in")
            MotionDemo(effect: .shake).specimen("Shake")
            MotionDemo(effect: .score).specimen("Count up")
        }
    }
}

private struct InterruptPreviews: PreviewProvider {
    static func scene(_ style: BBInterruptStyle, _ edge: BBInterruptPlacement.Edge, _ name: String) -> some View {
        ZStack {
            galleryText("gallery.start").font(BBFont.display)
            GalleryCoachPanel(style: style, placement: BBInterruptPlacement(edge: edge, angle: -4), dismiss: {})
        }
        .frame(width: 380, height: 650).background(BBColor.card)
        .preferredColorScheme(.dark).previewLayout(.sizeThatFits).previewDisplayName(name)
    }
    static var previews: some View {
        Group {
            scene(.speech, .bottomLeading, "Speech interrupt")
            scene(.shout, .bottomTrailing, "Shout interrupt")
            scene(.care, .leading, "Care interrupt")
            BBOvertimeBanner(message: galleryText("gallery.over"), elapsed: Text(verbatim: "+0:15")).specimen("Chill overtime")
            scene(.drillOvertime, .trailing, "Drill overtime")
            scene(.savageOvertime, .bottomLeading, "Savage overtime")
        }
    }
}
#endif
