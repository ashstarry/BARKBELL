// SPDX-License-Identifier: AGPL-3.0-only
import ActivityKit
import SwiftUI
import WidgetKit

/// A system-rendered date gauge. Its final quarter-second prints the overtime plate,
/// even when ActivityKit has coalesced the next extension/host update.
private struct DeadlineInk: View {
    let deadline: Date

    var body: some View {
        GeometryReader { box in
            ZStack {
                Color.black
                ProgressView(timerInterval: deadline.addingTimeInterval(-0.25)...deadline, countsDown: false) {
                    EmptyView()
                } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear).tint(.white)
                .frame(width:box.size.width + 12,height:4)
                .scaleEffect(x:1, y:max(2,box.size.height))
            }
            .frame(width:box.size.width,height:box.size.height).clipped()
            .compositingGroup().contrast(12).luminanceToAlpha()
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Comic pieces (the app's v2.css language; the extension does not link DesignSystem)

/// The rest surface's palette: `v2.css` lime / red / yellow / ink, and the mockup island's overtime red `#FF5A4F`.
private enum Ink {
    static let lime = Color(red: 184 / 255, green: 1, blue: 0)
    static let limeLine = Color(red: 0x3D / 255, green: 0x52 / 255, blue: 0)
    static let red = Color(red: 1, green: 0x24 / 255, blue: 0x24 / 255)
    static let overRed = Color(red: 1, green: 0x5A / 255, blue: 0x4F / 255)
    static let yellow = Color(red: 1, green: 0xD4 / 255, blue: 0)
    static let ink = Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255)
    static let text = Color(red: 0xF4 / 255, green: 0xF4 / 255, blue: 0xF6 / 255)
    static let dim = Color(red: 0x9A / 255, green: 0x9B / 255, blue: 0xA8 / 255)
    static let card = Color(red: 0x15 / 255, green: 0x15 / 255, blue: 0x1B / 255)
    /// CHILL's over-run card fill under the yellow (the in-app rest bar, `b6_week_chill.html`).
    static let gentleCard = Color(red: 0x1A / 255, green: 0x16 / 255, blue: 0x05 / 255)
}

/// The bundled faces (`Widgets/Fonts`, registered through `UIAppFonts`).
private enum Face {
    static func anton(_ size: CGFloat) -> Font { .custom("Anton-Regular", fixedSize: size) }
    static func barlow(_ size: CGFloat) -> Font { .custom("BarlowCondensed-ExtraBold", fixedSize: size) }
    static func barlowBold(_ size: CGFloat) -> Font { .custom("BarlowCondensed-Bold", fixedSize: size) }
    static func mono(_ size: CGFloat) -> Font { .custom("JetBrainsMonoRoman-ExtraBold", fixedSize: size) }
}

/// The coach's face in a coloured circle with an ink ring and a hard drop (`.island.live img`, `.say .who`).
private struct Face2: View {
    let image: String
    let fill: Color
    let size: CGFloat
    let ring: CGFloat
    let drop: CGFloat
    var body: some View {
        Image(image).resizable().scaledToFill()
            .frame(width: size - 2 * ring, height: size - 2 * ring).clipShape(Circle())
            .frame(width: size, height: size)
            .background { ZStack { if drop > 0 { Circle().fill(Color.black).offset(x: drop * 0.7, y: drop) }; Circle().fill(fill) } }
            .overlay { if ring > 0 { Circle().strokeBorder(Ink.ink, lineWidth: ring) } }
            .accessibilityHidden(true)
    }
}

/// A `.sticker`: Barlow 800 capitals on a colour, ink border, hard ink drop, tilted.
private struct Sticker: View {
    let text: String
    let fill: Color
    let ink: Color
    let size: CGFloat
    let angle: Double
    var body: some View {
        Text(verbatim: text).font(Face.barlow(size)).tracking(size * 0.1).foregroundStyle(ink).lineLimit(1).fixedSize()
            .padding(.horizontal, size * 0.6).padding(.vertical, size * 0.18)
            .background { ZStack { Rectangle().fill(Ink.ink).offset(x: 2.5, y: 2.5); Rectangle().fill(fill) } }
            .overlay { Rectangle().strokeBorder(Ink.ink, lineWidth: 2) }
            .rotationEffect(.degrees(angle))
    }
}

/// Picks the dimmed variant while the lock screen is in reduced luminance (Always-On).
private struct DimAware<Bright: View, Dim: View>: View {
    @ViewBuilder var bright: Bright
    @ViewBuilder var dimmed: Dim
    @Environment(\.isLuminanceReduced) private var reduced
    var body: some View { if reduced { dimmed } else { bright } }
}

struct BarkbellRestWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BarkbellRestAttributes.self) { context in
            phase(context) { over in lockScreen(context, over) }
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(spokenName(context)).accessibilityValue(Text(context.state.deadline,style:.timer))
            .activityBackgroundTint(.black).activitySystemActionForegroundColor(.white)
            .widgetURL(BuildIdentity.url("workout/" + context.attributes.workoutID.uuidString))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    phase(context) { over in
                        // The face hangs below its region (negative bottom padding) so the caption row starts
                        // under the sticker line instead of under the face's full height.
                        face(context, over, size: 54, ring: 2.5).padding(.leading, 4).padding(.top, 4).padding(.bottom, -10)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    phase(context) { over in
                        clock(context, over, font: Face.anton(36), tracking: 1.4)
                            .frame(maxWidth: .infinity, alignment: .trailing).frame(height: 44)
                            .padding(.trailing, 6).padding(.top, 6)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    phase(context) { over in
                        HStack(spacing: 7) {
                            Sticker(text: title(context, over), fill: over ? overAccent(context) : Ink.lime,
                                    ink: over && !context.state.gentle ? .white : Ink.ink, size: 12, angle: -2)
                            Text(verbatim: context.state.coach.uppercased()).font(Face.barlow(12)).tracking(1.4)
                                .foregroundStyle(Ink.dim).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    phase(context) { over in
                        VStack(alignment: .leading, spacing: 8) {
                            caption(context, over).font(Face.barlowBold(17)).foregroundStyle(Ink.text)
                                .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            rail(context, over)
                        }
                        .padding(.horizontal, 6).padding(.top, 2).padding(.bottom, 4)
                    }
                }
            } compactLeading: {
                phase(context) { over in face(context, over, size: 25, ring: 0) }
            } compactTrailing: {
                phase(context) { over in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(verbatim: shortTitle(context, over)).font(Face.mono(11))
                        clock(context, over, font: Face.mono(over ? 14 : 13), tracking: 0, overColor: islandOver(context)).frame(width: over ? 44 : 34, alignment: .trailing)
                    }
                    .foregroundStyle(over ? islandOver(context) : tint(context, false))
                }
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(spokenName(context)).accessibilityValue(Text(context.state.deadline,style:.timer))
            } minimal: {
                phase(context) { over in
                    clock(context, over, font: Face.mono(12), tracking: 0, plus: false).frame(width: 34)
                        .minimumScaleFactor(0.7)
                }
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(spokenName(context)).accessibilityValue(Text(context.state.deadline,style:.timer))
            }
            .keylineTint(context.state.overtime || context.isStale ? overAccent(context) : Ink.lime)
            .widgetURL(BuildIdentity.url("workout/" + context.attributes.workoutID.uuidString))
        }
    }

    // MARK: Lock screen (and the banner on phones without an island)

    /// The comic rest card: the coach's face on a lime (red) disc, the REST (OVERTIME) sticker over the coach's
    /// line, and the big system-driven clock; a lime (red) ink frame. Over time the face shouts and the clock counts up.
    /// On CHILL the over-run card is the in-app rest bar's: yellow on `#1A1605`, "REST IS OVER", the calm face.
    private func lockScreen(_ context: ActivityViewContext<BarkbellRestAttributes>, _ over: Bool) -> some View {
        let accent = over ? overAccent(context) : Ink.lime
        let gentle = over && context.state.gentle
        return HStack(spacing: 12) {
            face(context, over, size: 58, ring: 3)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Sticker(text: title(context, over), fill: accent, ink: over && !gentle ? .white : Ink.ink, size: 13, angle: -2)
                    Text(verbatim: context.state.coach.uppercased()).font(Face.barlow(13)).tracking(1.5)
                        .foregroundStyle(Ink.dim).lineLimit(1)
                }
                caption(context, over).font(Face.barlowBold(17)).foregroundStyle(Ink.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DimAware {
                clock(context, over, font: Face.anton(44), tracking: 1.8)
            } dimmed: {
                // Always-On coarsens a running timer to "1 minute"; show the clock time it ends (or ended) instead.
                VStack(alignment: .trailing, spacing: 0) {
                    Text(verbatim: copy(context, over ? "rest.dim.since" : "rest.dim.until"))
                        .font(Face.barlow(12)).tracking(1.4).foregroundStyle(Ink.dim)
                    Text(context.state.deadline, style: .time).font(Face.anton(30)).lineLimit(1).minimumScaleFactor(0.5)
                        .foregroundStyle(over ? overAccent(context) : tint(context, false))
                }
            }
            .frame(width: 118, alignment: .trailing)
        }
        .padding(.horizontal, 16).padding(.vertical, 15)
        .frame(maxWidth: .infinity)
        .background(gentle ? Ink.gentleCard : Color.black)
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(accent, lineWidth: 2.5).padding(5) }
    }

    // MARK: Pieces

    @ViewBuilder private func phase<Content: View>(_ context: ActivityViewContext<BarkbellRestAttributes>,
                                                    @ViewBuilder content: @escaping (Bool) -> Content) -> some View {
        let end = context.state.deadline
        if context.state.overtime || context.isStale || Date() >= end {
            content(true)
        } else {
            ZStack {
                content(false)
                content(true).background(.black).mask { DeadlineInk(deadline:end) }.accessibilityHidden(true)
            }
        }
    }

    private func tint(_ context: ActivityViewContext<BarkbellRestAttributes>,_ over: Bool) -> Color {
        over ? overAccent(context) : context.state.nearEnd ? Ink.yellow : Ink.lime
    }
    /// The over-run colour: yellow on CHILL, red on DRILL and SAVAGE.
    private func overAccent(_ context: ActivityViewContext<BarkbellRestAttributes>) -> Color {
        context.state.gentle ? Ink.yellow : Ink.red
    }
    /// The island's lighter over-run red (`#FF5A4F`), or the same yellow on CHILL.
    private func islandOver(_ context: ActivityViewContext<BarkbellRestAttributes>) -> Color {
        context.state.gentle ? Ink.yellow : Ink.overRed
    }
    private func copy(_ context: ActivityViewContext<BarkbellRestAttributes>, _ key: String) -> String {
        SharedCopy.text(key, .rest, language: context.state.language)
    }
    private func title(_ context: ActivityViewContext<BarkbellRestAttributes>,_ over: Bool) -> String {
        copy(context, !over ? "rest.title.running" : context.state.gentle ? "rest.title.gentle" : "rest.title.over")
    }
    /// The island's word before the clock (`REST 0:47`, `OVER +2:18`).
    private func shortTitle(_ context: ActivityViewContext<BarkbellRestAttributes>,_ over: Bool) -> String {
        copy(context, over ? "rest.short.over" : "rest.short.running")
    }
    /// Over time the face shouts on red; on CHILL it stays calm on yellow.
    private func face(_ context: ActivityViewContext<BarkbellRestAttributes>,_ over: Bool, size: CGFloat, ring: CGFloat) -> some View {
        let shout = over && !context.state.gentle
        return Face2(image: "coach_" + context.state.coach + (shout ? "_shout" : "_avatar"),
                     fill: over ? overAccent(context) : Ink.lime, size: size, ring: ring, drop: ring > 0 ? 3 : 0)
    }
    /// The system-driven clock: counts down to the deadline, then up from it (with a "+").
    private func clock(_ context: ActivityViewContext<BarkbellRestAttributes>,_ over: Bool, font: Font, tracking: CGFloat,
                       plus: Bool = true, overColor: Color? = nil) -> some View {
        (Text(verbatim: over && plus ? "+" : "") + Text(context.state.deadline,style:.timer))
        .multilineTextAlignment(.trailing)
        .font(font).tracking(tracking).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
        .foregroundStyle(over ? overColor ?? overAccent(context) : tint(context, false))
    }
    /// The coach's line with the system timer standing in for its `{seconds}` / `{overtime}` token.
    private func caption(_ context: ActivityViewContext<BarkbellRestAttributes>,_ over: Bool) -> Text {
        guard let parts = over ? context.state.overdueCaption : context.state.runningCaption else {
            return Text(verbatim: over ? context.state.lateLine : context.state.restLine)
        }
        guard !parts.token.isEmpty else { return Text(verbatim: parts.before) }
        let timer = Text(context.state.deadline, style: .timer).foregroundColor(over ? islandOver(context) : Ink.lime)
        return Text(verbatim: parts.before) + timer + Text(verbatim: parts.after)
    }
    /// The rest rail: lime and system-driven while resting (empties to the deadline), solid red once over.
    @ViewBuilder private func rail(_ context: ActivityViewContext<BarkbellRestAttributes>,_ over: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        if over {
            shape.fill(overAccent(context)).frame(height: 10).overlay { shape.strokeBorder(Ink.ink, lineWidth: 1.5) }
        } else {
            ProgressView(timerInterval: context.state.start...max(context.state.start.addingTimeInterval(1), context.state.deadline),
                         countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear).tint(tint(context, false))
                .scaleEffect(x: 1, y: 2.2, anchor: .center)
                .frame(height: 10)
        }
    }

    private func spokenName(_ context: ActivityViewContext<BarkbellRestAttributes>) -> Text {
        if context.isStale || context.state.overtime || Date() >= context.state.deadline {
            return Text(verbatim:title(context,true))
        }
        return Text(verbatim: copy(context, "rest.spoken"))
    }
}
