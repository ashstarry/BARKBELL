// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// MARK: - .btn — the one primary button

/// `.btn` (`v2.css`): the lime page action — Anton 24 uppercase, .04em, 3 pt ink border, radius 16, 60 pt tall,
/// `box-shadow: 0 6px 0 #000, 0 0 0 1.5px rgba(184,255,0,.35)`, the label and an optional `.ico` arrow (stroke 3)
/// 10 pt apart. Every primary button in the app is this style; the size variants the mockups write are parameters:
/// page action 60 / 24 / 16 (pack, star-up and the overtime key 58, 12C 54), `.ask .btn` 52 / 20 / 13 with the
/// drop alone (`ring: false`, drop 4).
public struct BBActionButtonStyle: ButtonStyle {
    let height: CGFloat
    let fontSize: CGFloat
    let radius: CGFloat
    let drop: CGFloat
    let arrow: CGFloat?
    let ring: Bool
    let fill: Color
    /// `arrow` is the trailing arrow's size (nil: none). `ring: false` drops the lime ring (`.ask .btn` overrides the
    /// box-shadow to the drop alone). `fill` (designed) recolours the face and its ring — `BBColor.red` for the one
    /// action that costs something (ending a workout that voids today's pack); every other button stays lime.
    public init(height: CGFloat = 60, fontSize: CGFloat = 24, radius: CGFloat = 16, drop: CGFloat = 6, arrow: CGFloat? = 26,
                ring: Bool = true, fill: Color = BBColor.lime) {
        self.height = height; self.fontSize = fontSize; self.radius = radius; self.drop = drop; self.arrow = arrow; self.ring = ring
        self.fill = fill
    }
    /// TASK-031: the filled big key is level 1 (`.bbKeySound(_:)` overrides it: START and the real FINISH are `.none`).
    public var keySound: BBKeySound { .big }
    public func makeBody(configuration: Configuration) -> some View {
        BBActionFace(style: self, pressed: configuration.isPressed, label: configuration.label)
            .bbKeyClick(pressed: configuration.isPressed, keySound)
    }
}

struct BBActionFace<Label: View>: View {
    let style: BBActionButtonStyle
    let pressed: Bool
    let label: Label
    @Environment(\.isEnabled) private var enabled
    @BBReduceMotion private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var scale: CGFloat = 1
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: style.radius)
        let sink = pressed && !reduceMotion ? style.drop - 1 : 0
        HStack(spacing: 10) {
            label
                .font(BBFont.face(.anton, style.fontSize, relativeTo: .title2))
                .tracking(bbTracking(0.04, style.fontSize)).textCase(.uppercase)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
            if let arrow = style.arrow { BBIcon(.arrow, size: arrow, stroke: 3).accessibilityHidden(true) }
        }
        .foregroundStyle(BBColor.ink)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: style.height * min(scale, 1.4))
        .background {
            ZStack {
                if style.ring { shape.inset(by: -1.5).fill(style.fill.opacity(0.35)) }
                shape.fill(Color.black).offset(y: style.drop - sink)
                shape.fill(style.fill)
                shape.strokeBorder(BBColor.ink, lineWidth: 3)
            }
        }
        .offset(y: sink)
        .opacity(enabled ? 1 : 0.45)
        .contentShape(Rectangle())
    }
}

/// A `.btn` with a ready label and no arrow (sheets and pages the mockups do not draw). Same face as
/// `BBActionButtonStyle(arrow: nil)`.
public struct BBPrimaryButton: View {
    let title: Text
    let action: () -> Void

    /// Resolves the label through the host string catalog.
    public init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.init(text: Text(title), action: action)
    }

    /// Accepts a label that the caller has already localized.
    public init(text: Text, action: @escaping () -> Void) {
        self.title = text
        self.action = action
    }

    public var body: some View {
        Button(action: action) { title }.buttonStyle(BBButtonStyle(.primary))
    }
}

/// Secondary outlined action (`.btn.ghost`) with a minimum 44-point target.
public struct BBOutlinedButton: View {
    let title: Text
    let action: () -> Void

    /// Resolves the label through the host string catalog.
    public init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.init(text: Text(title), action: action)
    }

    /// Accepts a label that the caller has already localized.
    public init(text: Text, action: @escaping () -> Void) {
        self.title = text
        self.action = action
    }

    public var body: some View {
        Button(action: action) { title }.buttonStyle(BBButtonStyle(.outlined))
    }
}

/// Applies v2 action styling to standard Buttons: `.primary` is `BBActionButtonStyle(arrow: nil)` (the one `.btn`),
/// `.outlined` / `ghost:` is the one `.btn.ghost`.
public struct BBButtonStyle: ButtonStyle {
    /// Main page action (`.btn`) or the outlined secondary (`.btn.ghost`).
    public enum Kind { case primary, outlined }
    let kind: Kind
    let ghost: GhostSize?

    /// `.btn.ghost` sizing: face height, Anton size, corner radius, and whether it fills the available width.
    public struct GhostSize: Sendable {
        public var height: CGFloat, fontSize: CGFloat, expands: Bool, lit: Bool, radius: CGFloat
        /// `lit` turns the outline into the lime action (used when the ghost becomes the obvious next step);
        /// `radius` is the CSS 10 unless a page overrides it (`.ask .btn` 13).
        public init(height: CGFloat = 36, fontSize: CGFloat = 14, expands: Bool = true, lit: Bool = false,
                    radius: CGFloat = 10) {
            self.height = height; self.fontSize = fontSize; self.expands = expands; self.lit = lit; self.radius = radius
        }
    }

    /// Chooses the button's visual hierarchy.
    public init(_ kind: Kind) { self.kind = kind; ghost = nil }
    /// An outlined `.btn.ghost` with explicit CSS sizing (e.g. the logger header's 38 pt / 15 pt FINISH).
    public init(ghost: GhostSize) { kind = .outlined; self.ghost = ghost }

    /// TASK-031: the filled key (`.primary`, or a ghost lit lime as the obvious next step) is level 1; the outlined
    /// ghost is a small key.
    // DECISION: the task names "everything else = level 3"; its table's level 3 is "back", but its title counts
    // three click levels (big, choice, small) and most ghost / custom keys are neither back nor choice, so the
    // default of every non-filled style is the small key. Back and choice keys say so with `.bbKeySound`.
    public var keySound: BBKeySound { kind == .primary || ghost?.lit == true ? .big : .small }

    public func makeBody(configuration: Configuration) -> some View {
        face(configuration).bbKeyClick(pressed: configuration.isPressed, keySound)
    }

    @ViewBuilder private func face(_ configuration: Configuration) -> some View {
        if kind == .outlined {
            BBGhostFace(size: ghost ?? GhostSize(), pressed: configuration.isPressed, label: configuration.label)
        } else {
            BBActionFace(style: BBActionButtonStyle(arrow: nil), pressed: configuration.isPressed, label: configuration.label)
        }
    }
}

/// `.btn.ghost`: transparent, 2 pt `#4A4B58` outline, radius 10, Anton uppercase with .04em tracking, padding 0 12.
/// The visible face keeps the CSS height; the tap area is at least 44 pt.
struct BBGhostFace<Label: View>: View {
    @Environment(\.isEnabled) private var enabled
    let size: BBButtonStyle.GhostSize
    let pressed: Bool
    let label: Label
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        label
            .font(BBFont.face(.anton, size.fontSize, relativeTo: .body))
            .textCase(.uppercase).tracking(size.fontSize * 0.04)
            .multilineTextAlignment(.center).lineLimit(2)
            .foregroundStyle(size.lit ? BBColor.ink : BBColor.text)
            .padding(.horizontal, 12 + 2)
            .frame(maxWidth: size.expands ? .infinity : nil, minHeight: size.height * scale)
            .bbBox(size.radius, fill: size.lit ? BBColor.lime : .clear, border: size.lit ? BBColor.ink : BBColor.ghostLine,
                   width: 2)
            .opacity(!enabled ? 0.45 : pressed ? 0.7 : 1)
            .bbHitArea(width: 44, height: size.height * scale)
    }
}

/// A single-select control with a tilted yellow face when selected.
public struct BBSelectionChip: View {
    let title: Text
    let isSelected: Bool
    let action: () -> Void

    /// Selection and updates are owned by the parent.
    public init(_ title: LocalizedStringKey, isSelected: Bool, action: @escaping () -> Void) {
        self.init(text: Text(title), isSelected: isSelected, action: action)
    }

    /// Accepts a prelocalized label and externally managed selection.
    public init(text: Text, isSelected: Bool, action: @escaping () -> Void) {
        self.title = text
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            title.font(BBFont.font(.display, size: 17)).textCase(.uppercase)
                .foregroundStyle(isSelected ? BBColor.ink : BBColor.text)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .bbPlate(RoundedRectangle(cornerRadius: BBMetric.Radius.chip), fill: isSelected ? BBColor.yellow : BBColor.card,
                         outline: isSelected ? BBColor.ink : BBColor.line,
                         width: 2, shadow: isSelected ? BBMetric.Shadow.chip : .zero)
                .rotationEffect(isSelected ? BBMetric.Tilt.chip : .zero)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.choice)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A taped piece of newsprint for coach annotations or notes.
public struct BBPaperNote<Content: View>: View {
    let content: Content

    /// Inserts the caller's content and provides paper, ink and marker typography.
    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        content.font(BBFont.marker).foregroundStyle(BBColor.ink)
            .padding(16)
            .bbPlate(RoundedRectangle(cornerRadius: BBMetric.Radius.chip), fill: BBColor.paper)
            .overlay(alignment: .topLeading) {
                Rectangle().fill(BBColor.yellow.opacity(0.8))
                    .frame(width: 54, height: 14).rotationEffect(.degrees(-13))
                    .offset(x: 4, y: -6).accessibilityHidden(true)
            }
            .rotationEffect(BBMetric.Tilt.note)
    }
}

// MARK: - .sticker — the one sticker

/// `.sticker` (`v2.css`): lime, 2.5 pt ink border, `3px 3px 0` ink drop, Barlow 800 12 capitals with .08em tracking,
/// padding 3 9, `rotate(-2deg)`. Every sticker in the app is this one; `size`, `angle` and `tint` are the overrides the
/// mockups write inline (pack labels 14, the coach card's 13 at −3° / 7°, paper and white fills).
public struct BBSticker: View {
    let title: Text
    let tint: Color
    let size: CGFloat
    let angle: Double

    /// Accepts an already localized label and its paper colour.
    public init(_ title: Text, tint: Color = BBColor.lime, size: CGFloat = 12, angle: Double = -2) {
        self.title = title; self.tint = tint; self.size = size; self.angle = angle
    }

    public var body: some View {
        BBStickerBox(fill: tint, angle: angle) { BBSticker.lettering(title, size: size) }
    }

    /// The sticker's lettering (Barlow 800, .08em, capitals, one line) for content built around it. No
    /// `OnbScale.advanceFix` here: measured against the mockups (PLAN "You are here", the splash's "Free forever"),
    /// the plain CSS tracking lands closer on these one-line labels.
    static func lettering(_ text: Text, size: CGFloat) -> some View {
        text.font(BBFont.face(.barlow(800), size, relativeTo: .caption)).tracking(size * 0.08).textCase(.uppercase)
            .lineLimit(1).fixedSize()
    }
}

/// The `.sticker` box around any content: the border is drawn inside, so the padding includes its 2.5 pt.
struct BBStickerBox<Content: View>: View {
    let fill: Color
    let angle: Double
    @ViewBuilder let content: Content
    var body: some View {
        content.foregroundStyle(BBColor.ink)
            .padding(.horizontal, 9 + 2.5).padding(.vertical, 3 + 2.5)
            .bbBox(0, fill: fill, border: BBColor.ink, width: 2.5, shadow: CGSize(width: 3, height: 3))
            .rotationEffect(.degrees(angle))
    }
}

/// Double-line ink stamp for signed pacts and confirmations.
public struct BBStamp: View {
    let title: Text
    let ink: Color

    /// Ink defaults to black for placing the stamp on paper.
    public init(_ title: Text, ink: Color = BBColor.ink) { self.title = title; self.ink = ink }

    public var body: some View {
        title.font(BBFont.font(.typewriter, size: 17)).bold().textCase(.uppercase)
            .padding(5).overlay(Rectangle().strokeBorder(ink, lineWidth: 1))
            .padding(3).overlay(Rectangle().strokeBorder(ink, lineWidth: 2.5))
            .foregroundStyle(ink).rotationEffect(BBMetric.Tilt.stamp)
    }
}

/// A large value and optional unit grouped with their label for VoiceOver.
public struct BBStatTile: View {
    let label: Text
    let value: Text
    let unit: Text?

    /// Supply formatted values and localized labels from the feature.
    public init(label: Text, value: Text, unit: Text? = nil) {
        self.label = label; self.value = value; self.unit = unit
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            label.font(BBFont.font(.body, size: 14, relativeTo: .subheadline))
                .textCase(.uppercase).tracking(0.8).foregroundStyle(BBColor.dim)
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                value.font(BBFont.font(.display, size: 28, relativeTo: .title2)).foregroundStyle(BBColor.text)
                unit?.font(BBFont.body).foregroundStyle(BBColor.dim)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .bbPlate(RoundedRectangle(cornerRadius: 16), fill: BBColor.card, outline: BBColor.line, width: 1.5, shadow: .zero)
        .accessibilityElement(children: .combine)
    }
}

/// Segmented progress across a known number of steps.
public struct BBProgressPips: View {
    let completed: Int
    let total: Int
    let label: Text

    /// Pass a descriptive label for assistive technology.
    public init(completed: Int, total: Int, label: Text) {
        self.completed = completed; self.total = total; self.label = label
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(0, total), id: \.self) { i in
                Capsule().fill(i < completed ? BBColor.lime : BBColor.line).frame(height: 5)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(label)
        .accessibilityValue(Text(verbatim: "\(min(max(0, completed), max(0, total))) / \(max(0, total))"))
    }
}

/// For buttons whose label is already a finished comic face (cells, ticks, icon keys, links): no system tint and
/// no disabled fade — a logged set must keep its full colours — just a brief press dip.
public struct BBPressStyle: ButtonStyle {
    public init() {}
    /// TASK-031: a custom key is a small key unless `.bbKeySound(_:)` says otherwise (choice, back, big, none).
    public var keySound: BBKeySound { .small }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
            .bbKeyClick(pressed: configuration.isPressed, keySound)
    }
}
