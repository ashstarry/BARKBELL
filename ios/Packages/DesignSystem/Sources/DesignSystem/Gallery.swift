// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG
import SwiftUI

func galleryText(_ key: String) -> Text { Text(LocalizedStringKey(key), tableName: "Gallery", bundle: .module) }

/// Interactive engineering gallery. Host in a debug-only navigation destination.
public struct BBDesignGallery: View {
    let characterImage: Image?
    @State private var tab = BBTab.train
    @State private var selected = true
    @State private var score = 0
    @State private var steps = 2
    @State private var event: BBInterruptStyle?
    @State private var reduced = false
    @State private var tail = BBBalloonTail.bottomLeading
    @State private var edge: BBInterruptPlacement.Edge?

    /// Opens the gallery with default selection and system accessibility settings.
    public init(characterImage: Image? = nil) { self.characterImage = characterImage }

    public var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    galleryText("gallery.title").font(BBFont.display).accessibilityAddTraits(.isHeader)
                    Group {
                        galleryText("gallery.ink").font(BBFont.body)
                        galleryText("gallery.sealed").font(BBFont.typewriter)
                        BBPrimaryButton(text: galleryText("gallery.start")) { score += 100 }
                        BBPrimaryButton(text: galleryText("gallery.start")) {}.disabled(true)
                        BBOutlinedButton(text: galleryText("gallery.reset")) { score = 0 }
                        BBOutlinedButton(text: galleryText("gallery.reset")) {}.disabled(true)
                        HStack {
                            BBActionFace(style: BBActionButtonStyle(arrow: nil), pressed: true, label: galleryText("gallery.held"))
                            BBGhostFace(size: .init(), pressed: true, label: galleryText("gallery.held"))
                        }
                        HStack {
                            BBSelectionChip(text: galleryText("gallery.chill"), isSelected: selected) { selected = true }
                            BBSelectionChip(text: galleryText("gallery.drill"), isSelected: !selected) { selected = false }
                        }
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        BBSpeechBalloon(text: galleryText("gallery.rest"), style: .shout)
                        Picker(selection: $tail) {
                            ForEach(BBBalloonTail.allCases, id: \.self) { placement in
                                galleryText("tail." + String(describing: placement)).tag(placement)
                            }
                        } label: { galleryText("gallery.tail") }
                        BBSpeechBalloon(text: galleryText("gallery.care"), style: .care, tail: tail)
                        BBSpeechBalloon(text: galleryText("gallery.mutter"), style: .mutter)
                        ForEach(BBBalloonTail.allCases, id: \.self) { tail in
                            BBSpeechBalloon(text: galleryText("gallery.move"), tail: tail)
                        }
                    }
                    Group {
                        BBSoundWord(galleryText("gallery.clang")).bbShake(trigger: score)
                        BBPaperNote {
                            VStack(alignment: .leading, spacing: 12) {
                                galleryText("gallery.rerack")
                                BBStamp(galleryText("gallery.sealed"))
                            }
                        }
                        BBSticker(galleryText("gallery.pack"))
                        BBStatTile(label: galleryText("gallery.time"), value: Text(verbatim: "24"), unit: galleryText("gallery.minutes"))
                        Stepper(value: $steps, in: 0...5) {
                            galleryText("gallery.progress")
                        }
                        BBProgressPips(completed: steps, total: 5, label: galleryText("gallery.progress"))
                        HStack {
                            ForEach(0..<3) { index in
                                BBCardPip(isActive: index < 2, label: galleryText(index < 2 ? "gallery.live" : "gallery.wait")) {
                                    CardSample(tier: BBCardTier.allCases[index])
                                }
                            }
                        }
                    }
                    ForEach([false, true], id: \.self) { foil in
                        VStack(alignment: .leading) {
                            galleryText(foil ? "gallery.foil" : "gallery.cards").font(BBFont.body)
                            HStack {
                                ForEach(BBCardTier.allCases, id: \.self) { tier in
                                    BBCardFrame(tier, isFoil: foil) { CardSample(tier: tier) }
                                        .aspectRatio(0.7, contentMode: .fit)
                                        .accessibilityLabel(galleryText("gallery." + String(tier.rawValue)))
                                }
                            }
                        }
                    }
                    BBTabBar(selection: $tab, label: { galleryText("tab." + $0.rawValue) })
                    Toggle(isOn: $reduced) { galleryText("gallery.reduced") }.tint(BBColor.lime)
                    HStack {
                        BBSoundWord(galleryText("gallery.clang")).bbPunchIn().id(score).bbShake(trigger: score)
                        BBCountUp(score)
                        BBOutlinedButton(text: galleryText("gallery.score")) { score += 100 }
                    }
                    BBOvertimeBanner(message: galleryText("gallery.over"), elapsed: Text(verbatim: "+0:15"))
                    Picker(selection: $edge) {
                        galleryText("gallery.random").tag(Optional<BBInterruptPlacement.Edge>.none)
                        ForEach(BBInterruptPlacement.Edge.allCases, id: \.self) { edge in
                            galleryText("tail." + String(describing: edge)).tag(Optional(edge))
                        }
                    } label: { galleryText("gallery.edge") }
                    ForEach(GalleryInterrupt.allCases, id: \.self) { entry in
                        BBOutlinedButton(text: galleryText(entry.rawValue)) { event = entry.style }
                    }
                }
                .padding(20)
            }
            .accessibilityHidden(event != nil)
            if let event {
                GalleryCoachPanel(style: event, characterImage: characterImage,
                                placement: edge.map { BBInterruptPlacement(edge: $0, angle: -4) },
                                dismiss: { self.event = nil })
            }
        }
        .bbFoilMotionScope()
        .environment(\.galleryReduceMotion, reduced)
        .foregroundStyle(BBColor.text).background(BBColor.background).preferredColorScheme(.dark)
    }
}

struct GalleryCoachPanel: View {
    let style: BBInterruptStyle
    var characterImage: Image? = nil
    var placement: BBInterruptPlacement? = nil
    let dismiss: () -> Void

    var body: some View {
        let overtime = style == .drillOvertime || style == .savageOvertime
        BBCoachInterrupt(style: style, message: galleryText(overtime ? "gallery.over" : style == .care ? "gallery.care" : "gallery.rest"),
                         sound: style == .shout ? galleryText("gallery.clang") : nil,
                         overtime: overtime ? Text(verbatim: "+2:18") : nil,
                         placement: placement, onDismiss: dismiss) {
            if let characterImage {
                characterImage.resizable().scaledToFit()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 26).fill(BBColor.paper)
                    VStack {
                        Text(verbatim: "MACK").font(BBFont.display)
                        Text(verbatim: "01").font(BBFont.font(.display, size: 92))
                    }.foregroundStyle(BBColor.ink)
                }.aspectRatio(0.70, contentMode: .fit)
            }
        } actions: {
            BBPrimaryButton(text: galleryText("gallery.next")) { dismiss() }
        }
    }
}

private enum GalleryInterrupt: String, CaseIterable {
    case speech = "gallery.speech", shout = "gallery.shout", care = "gallery.caring",
         drill = "gallery.otDrill", savage = "gallery.otSavage"
    var style: BBInterruptStyle {
        switch self {
        case .speech: return .speech
        case .shout: return .shout
        case .care: return .care
        case .drill: return .drillOvertime
        case .savage: return .savageOvertime
        }
    }
}

struct CardSample: View {
    let tier: BBCardTier
    var body: some View {
        ZStack {
            Color(bbRGB: 0x372350)
            BBTabIcon(.train).foregroundStyle(BBColor.lime).padding(4)
            VStack {
                HStack {
                    Text(verbatim: String(repeating: "★", count: tier.rawValue))
                        .font(BBFont.font(.digits, size: 13, relativeTo: .caption))
                        .foregroundStyle(BBColor.yellow).padding(2).background(BBColor.ink)
                    Spacer()
                }
                Spacer()
            }
        }
    }
}

// PreviewProvider works in standalone package builds as well as the host workspace.
private struct GalleryPreviews: PreviewProvider {
    static var previews: some View {
        Group {
            BBDesignGallery().previewDisplayName("English")
            BBDesignGallery().environment(\.locale, Locale(identifier: "es")).previewDisplayName("Español")
            BBDesignGallery().environment(\.dynamicTypeSize, .accessibility2).previewDisplayName("Accessibility")
        }
    }
}
#endif
