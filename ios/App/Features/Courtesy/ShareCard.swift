// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftData
import BarkbellData
import SwiftUI
import UIKit

// TASK-017 Part E: a picture of the moment, drawn in the app (no network): the record or milestone, the number, the
// coach's small face and the BARKBELL mark (Tank), in 9:16 and 1:1. Shared through the system share sheet with no
// link, no account and no tracking. Words come from the string catalog; nothing about body weight, ever.

/// What the picture says, already localized.
struct ShareCardModel: Equatable {
    /// "NEW PR" / "WORKOUT 10".
    var kicker: String
    /// The hero: "100 kg × 5", "10", "1".
    var number: String
    /// Under the number: the exercise, or what was counted.
    var label: String
    var coachID: String

    /// A record set: the exercise and the lifted load (never body weight).
    static func record(exercise: String, line: String, coachID: String, copy: TrainingCopy) -> ShareCardModel {
        ShareCardModel(kicker: copy.text("courtesy.share.record"), number: line, label: exercise, coachID: coachID)
    }

    /// A milestone.
    static func milestone(_ m: CourtesyMilestone, coachID: String, copy: TrainingCopy) -> ShareCardModel {
        let number: String = switch m {
        case .firstWorkout, .firstRecord, .firstThreeStar, .pactYear: "1"
        default: TrainingNumber.count(m.workoutCount ?? 0)
        }
        let label: String = switch m {
        case .firstWorkout: copy.text("courtesy.share.label.workout")
        case .workouts10, .workouts50, .workouts100: copy.text("courtesy.share.label.workouts")
        case .firstRecord: copy.text("courtesy.share.label.record")
        case .firstThreeStar: copy.text("courtesy.share.label.threeStar")
        case .pactYear: copy.text("courtesy.share.label.year")
        }
        return ShareCardModel(kicker: copy.text("courtesy.milestone." + m.rawValue + ".title"), number: number,
                              label: label, coachID: coachID)
    }
}

enum ShareRatio: String, CaseIterable, Identifiable {
    case story, square
    var id: String { rawValue }
    /// Points of the drawing (rendered at 3×: 1080 × 1920 and 1080 × 1080).
    var size: CGSize { self == .story ? CGSize(width: 360, height: 640) : CGSize(width: 360, height: 360) }
}

/// The picture itself.
struct ShareCardView: View {
    let model: ShareCardModel
    let ratio: ShareRatio
    @Environment(\.locale) private var locale

    var body: some View {
        let story = ratio == .story
        ZStack {
            BBColor.background
            // A lime impact burst behind the number.
            BBJaggedBurst(points: 18, seed: 11, depth: 0.22)
                .fill(BBColor.lime.opacity(0.16))
                .overlay(BBJaggedBurst(points: 18, seed: 11, depth: 0.22).stroke(BBColor.lime.opacity(0.5), lineWidth: 2))
                .frame(width: story ? 400 : 330, height: story ? 400 : 300)
                .offset(y: story ? -10 : 8)
            VStack(spacing: 0) {
                mark.padding(.top, story ? 34 : 18)
                Spacer(minLength: 0)
                hero(story)
                Spacer(minLength: 0)
                foot.padding(.bottom, story ? 34 : 16)
            }
            .padding(.horizontal, 22)
        }
        .frame(width: ratio.size.width, height: ratio.size.height)
        .clipped()
        .foregroundStyle(BBColor.text)
    }

    /// Tank and the name.
    private var mark: some View {
        HStack(spacing: 9) {
            Image("IconPreviewMain").resizable().scaledToFill().frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(BBColor.ink, lineWidth: 2) }
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.black).offset(x: 2, y: 3))
                .rotationEffect(.degrees(-4))
            Text(verbatim: "BARKBELL").font(BBFont.face(.anton, 24, relativeTo: .title2)).tracking(24 * 0.06)
        }
    }

    private func hero(_ story: Bool) -> some View {
        VStack(spacing: story ? 14 : 8) {
            BBSticker(Text(verbatim: model.kicker), tint: BBColor.yellow, size: story ? 15 : 13, angle: -3)
            // The hero steps down until it fits the card's width ("120 kg × 5" is longer than "10").
            ViewThatFits(in: .horizontal) {
                ForEach([1.0, 0.84, 0.7, 0.6, 0.5, 0.42], id: \.self) { k in
                    BBStrokedLettering(Text(verbatim: model.number), face: .anton, size: (story ? 92 : 70) * k, fill: BBColor.lime,
                                       stroke: 3, drop: CGSize(width: 5, height: 6), tracking: 0.01)
                        .fixedSize()
                }
            }
            .frame(maxWidth: 300)
            Text(verbatim: model.label.uppercased(with: locale))
                .font(BBFont.face(.barlow(800), story ? 22 : 18, relativeTo: .title3)).tracking(0.6)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
        }
    }

    /// The coach's small face and the quiet tag line.
    private var foot: some View {
        HStack(spacing: 10) {
            TrainingArt.coach(model.coachID, "avatar").scaledToFill().frame(width: 40, height: 40).clipShape(Circle())
                .frame(width: 46, height: 46).background(Circle().fill(BBColor.lime))
                .overlay { Circle().strokeBorder(BBColor.ink, lineWidth: 2.5) }
                .background { Circle().fill(Color.black).offset(x: 3, y: 3) }
            Text(verbatim: model.coachID.uppercased()).font(BBFont.face(.anton, 18, relativeTo: .headline)).tracking(18 * 0.04)
            Spacer(minLength: 0)
            Text(verbatim: TrainingCopy(locale: locale).text("courtesy.share.tag"))
                .font(BBFont.face(.barlow(700), 13, relativeTo: .caption)).foregroundStyle(BBColor.dim)
        }
    }

    /// The picture as a 3× image.
    @MainActor static func render(_ model: ShareCardModel, ratio: ShareRatio, locale: Locale) -> UIImage? {
        let renderer = ImageRenderer(content: ShareCardView(model: model, ratio: ratio)
            .environment(\.locale, locale).environment(\.dynamicTypeSize, .large))
        renderer.scale = 3
        renderer.isOpaque = true
        return renderer.uiImage
    }
}

/// The share step: the picture, a story / square switch, and the system share sheet.
struct ShareCardSheet: View {
    let model: ShareCardModel
    @State private var ratio: ShareRatio = .story
    @State private var image: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsSheet(title: "courtesy.share.title", closeID: "courtesy.share.close") {
            ShareCardView(model: model, ratio: ratio)
                .environment(\.dynamicTypeSize, .large)
                .scaleEffect(ratio == .story ? 0.62 : 0.86, anchor: .top)
                .frame(width: ratio.size.width * (ratio == .story ? 0.62 : 0.86),
                       height: ratio.size.height * (ratio == .story ? 0.62 : 0.86), alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(BBColor.line, lineWidth: 1.5) }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: [model.kicker, model.number, model.label].joined(separator: ", ")))
                .accessibilityIdentifier("courtesy.share.preview")
            SettingsSegments(options: ShareRatio.allCases.map { .init(id: $0.rawValue, label: copy.text("courtesy.share." + $0.rawValue)) },
                             selected: ratio.rawValue, idPrefix: "courtesy.share.ratio.") { ratio = ShareRatio(rawValue: $0) ?? .story }
            if let image {
                ShareLink(item: Image(uiImage: image),
                          preview: SharePreview(Text(verbatim: model.kicker), image: Image(uiImage: image))) {
                    Text(verbatim: copy.text("courtesy.share.go"))
                }
                .buttonStyle(BBActionButtonStyle(height: 54, fontSize: 21, arrow: nil))
                .accessibilityIdentifier("courtesy.share.go")
            }
            SettingsType.note(Text(verbatim: copy.text("courtesy.share.note"))).frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
        .task(id: ratio) { image = ShareCardView.render(model, ratio: ratio, locale: locale) }
    }
}

/// The small share key on the result's first beat (`WorkoutBeat`): shares the best record of the workout.
struct CourtesyShareKey: View {
    let model: ShareCardModel?
    @State private var open = false
    @Environment(\.locale) private var locale

    var body: some View {
        if let model {
            Button { open = true } label: {
                HStack(spacing: 7) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .heavy)).accessibilityHidden(true)
                    Text(verbatim: TrainingCopy(locale: locale).text("courtesy.share.key"))
                }
            }
            .buttonStyle(BBButtonStyle(ghost: .init(height: 38, fontSize: 15, expands: false)))
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("reward.workout.share")
            .sheet(isPresented: $open) { ShareCardSheet(model: model).environment(\.locale, locale) }
        }
    }
}
