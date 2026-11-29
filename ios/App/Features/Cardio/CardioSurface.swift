// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// Everything the cardio workbench draws, already formatted, with the action behind each control. Built from the
/// live session by `CardioWorkbenchView` and from fixed data by `CardioFixture`, so both go through `CardioSurface`.
struct CardioModel {
  enum Mode: String, CaseIterable { case incline, resistance, tabata, emom }

  struct Preset: Identifiable {
    let id: String
    let label: String
    let on: Bool
    /// nil = a label, not a key (CUSTOM, the interval recipes).
    let action: (() -> Void)?
  }

  struct Step {
    let id: String
    let label: String
    let disabled: Bool
    let less: () -> Void
    let more: () -> Void
  }

  enum Footer {
    /// −/+ keys (accessibility label "Decrease <label>", identifiers `cardio.<id>.minus` / `.plus`).
    case steps(Step)
    /// The time bar and its caption.
    case bar(progress: Double, caption: String)
    /// One full-width key (the EMOM split).
    case key(id: String, label: String, accessibility: String, action: () -> Void)
    case none
  }

  struct Tile: Identifiable {
    let id: String
    let label: String
    /// Accessibility identifier on the label (the interval phase is `cardio.phase`).
    var labelID: String? = nil
    let value: String
    var unit: String? = nil
    let tone: BBCardioTone
    let footer: Footer
    /// A tile that is itself a key (the running clock pauses and resumes).
    var tap: (id: String, label: String, action: () -> Void)? = nil
  }

  struct Firing {
    let title: String
    let detail: String
    let payoff: String
    let countdown: String
    let art: String?
  }

  var startedAt: Date
  var summary: String
  var mode: Mode
  var began: Bool
  var title: String
  var artID: String?
  var presets: [Preset]
  var tiles: [Tile]
  var firing: Firing?
  var cta: String
  var ctaStarts: Bool
}

/// Every user action of the workbench that is not carried by the model.
struct CardioActions {
  var close: () -> Void = {}
  var finish: () -> Void = {}
  var mode: (CardioModel.Mode) -> Void = { _ in }
  var machine: () -> Void = {}
  var cta: () -> Void = {}
  var unwell: () -> Void = {}
}

/// Screen 09B, the cardio workbench, laid out from `b3_cardio_overtime.html` (left phone) and `v2.css`.
/// Element numbers refer to `ios/build/ui/09B_cardio/INVENTORY.md`.
struct CardioSurface<Whisper: View>: View {
  let model: CardioModel
  let actions: CardioActions
  @ViewBuilder let whisper: () -> Whisper
  @Environment(\.locale) private var locale

  private func copy(_ key: String, _ args: CVarArg...) -> String {
    args.isEmpty ? WorkoutCopy.text(key, locale) : String(format: WorkoutCopy.text(key, locale), locale: locale, arguments: args)
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      ScrollView {
        VStack(spacing: 9) {
          modes.padding(.top, 10)
          hero.padding(.top, 3)
          if !model.presets.isEmpty { presets }
          tiles
          if let firing = model.firing { firingRow(firing) }
        }
        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 12)
        // 6 · `.whisper`: floats 21.6 pt under the last row; it never takes layout space.
        .overlay(alignment: .bottomLeading) {
          whisper().alignmentGuide(.bottom) { $0[.top] - 6.6 }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .registerWorkoutArt(.viewport)
      cta
      Button(action: actions.unwell) {
        BBBail(lead: Text(verbatim: copy("Not feeling right?")), link: Text(verbatim: copy("End early and keep your cards")), size: 13)
          .frame(maxWidth: .infinity, minHeight: 17)
      }
      .buttonStyle(BBPressStyle()).bbKeySound(.small).padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 18)
      .bbHitArea(width: 300, height: 17)
      .accessibilityIdentifier("cardio.unwell")
    }
    .ignoresSafeArea(.container, edges: .bottom)
    .foregroundStyle(BBColor.text)
  }

  // MARK: 1 · .lhead (the logger's header)

  private var header: some View {
    HStack(spacing: 10) {
      Button(action: actions.close) { BBIconButtonFace(.down) }
        .buttonStyle(BBPressStyle()).bbKeySound(.back)
        .accessibilityLabel(Text(verbatim: copy("Back to training"))).accessibilityIdentifier("cardio.close")
      LoggerTick { now in
        BBWorkoutClock(
          time: Text(verbatim: WorkoutCopy.longClock(now.timeIntervalSince(model.startedAt))),
          summary: Text(verbatim: model.summary), summarySize: 13)
      }
      Spacer(minLength: 0)
      Button(action: actions.finish) { Text(verbatim: copy("Finish")) }
        .buttonStyle(BBButtonStyle(ghost: .init(height: 38, fontSize: 15, expands: false))).bbKeySound(.big)
        .fixedSize()
        .accessibilityIdentifier("cardio.finish")
    }
    .frame(minHeight: 39)
    .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 10)
    .overlay(alignment: .bottom) { Color(bbRGB: 0x1E1E26).frame(height: 1.5) }
    .padding(.bottom, 1.5)
  }

  // MARK: 2 · .modes

  private var modes: some View {
    HStack(spacing: 8) {
      modeKey(.incline, .resistance)
      modeKey(.tabata, .emom)
    }
  }

  private func modeKey(_ a: CardioModel.Mode, _ b: CardioModel.Mode) -> some View {
    let on = model.mode == a || model.mode == b
    return BBCardioMode(on: on) {
      HStack(spacing: 0) {
        half(a, on: on)
        Text(verbatim: " / ").accessibilityHidden(true)
        half(b, on: on)
      }
    }
  }

  private func half(_ mode: CardioModel.Mode, on: Bool) -> some View {
    let selected = model.mode == mode
    let title: String =
      switch mode {
      case .incline: copy("Incline")
      case .resistance: copy("Resistance")
      case .tabata: copy("Tabata")
      case .emom: copy("EMOM")
      }
    return Button {
      actions.mode(mode)
    } label: {
      // Inside the lit key the half that is not in use steps back, so the two halves read as a choice.
      Text(verbatim: title).opacity(on && !selected ? 0.5 : 1)
        .frame(minHeight: 40).contentShape(Rectangle())
    }
    .buttonStyle(BBPressStyle()).bbKeySound(.choice)
    .disabled(model.began && !selected)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("cardio.mode.\(mode.rawValue)")
  }

  // MARK: 3 · .hero

  private var hero: some View {
    BBCardioHero(title: Text(verbatim: model.title)) {
      if let id = model.artID {
        TrainingArt.exercise(id).aspectRatio(contentMode: .fill)
      } else {
        Image(systemName: "figure.walk").resizable().scaledToFit().padding(28)
          .foregroundStyle(BBColor.ink).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    } key: {
      Button(action: actions.machine) { BBCardioHeroKey(.swap) }
        .buttonStyle(BBPressStyle()).bbKeySound(.small).disabled(model.began)
        .accessibilityLabel(Text(verbatim: copy("Choose your cardio"))).accessibilityIdentifier("cardio.machine")
    }
    .accessibilityElement(children: .contain)
    .registerWorkoutArt(.image)
  }

  // MARK: 4 · .presets

  private var presets: some View {
    HStack(spacing: 8) {
      ForEach(model.presets) { preset in
        if let action = preset.action {
          Button(action: action) { BBCardioPreset(Text(verbatim: preset.label), on: preset.on) }
            .buttonStyle(BBPressStyle()).bbKeySound(.choice)
            .frame(minHeight: 44)
            .accessibilityLabel(Text(verbatim: preset.label))
            .accessibilityAddTraits(preset.on ? .isSelected : [])
        } else {
          BBCardioPreset(Text(verbatim: preset.label), on: preset.on)
            .accessibilityAddTraits(preset.on ? .isSelected : [])
        }
      }
      Spacer(minLength: 0)
    }
    .frame(height: 33)
  }

  // MARK: 5 · .tiles

  private var tiles: some View {
    BBCardioTileRow {
      ForEach(model.tiles) { tile in tileView(tile) }
    }
  }

  @ViewBuilder private func tileView(_ tile: CardioModel.Tile) -> some View {
    let face = BBCardioTile(
      label: Text(verbatim: tile.label), value: Text(verbatim: tile.value), unit: tile.unit.map { Text(verbatim: $0) },
      tone: tile.tone
    ) {
      footer(tile)
    }
    if let tap = tile.tap {
      Button(action: tap.action) { face }
        .buttonStyle(BBPressStyle()).bbKeySound(.smallFelt)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: tap.label))
        .accessibilityValue(Text(verbatim: tile.value))
        .accessibilityIdentifier(tap.id)
    } else if let id = tile.labelID {
      // The interval tile is addressed by its phase (`cardio.phase`); its keys stay reachable inside it.
      face.accessibilityElement(children: .contain).accessibilityIdentifier(id)
    } else {
      face.accessibilityElement(children: .contain)
    }
  }

  @ViewBuilder private func footer(_ tile: CardioModel.Tile) -> some View {
    switch tile.footer {
    case .steps(let step):
      HStack(spacing: 6) {
        Button(action: step.less) { BBCardioStepKey(Text(verbatim: "−")) }
          .buttonStyle(BBPressStyle()).bbKeySound(.smallFelt)
          .accessibilityLabel(Text(verbatim: copy("Decrease %@", step.label)))
          .accessibilityIdentifier("cardio.\(step.id).minus")
        Button(action: step.more) { BBCardioStepKey(Text(verbatim: "+")) }
          .buttonStyle(BBPressStyle()).bbKeySound(.smallFelt)
          .accessibilityLabel(Text(verbatim: copy("Increase %@", step.label)))
          .accessibilityIdentifier("cardio.\(step.id).plus")
      }
      .disabled(step.disabled).opacity(step.disabled ? 0.4 : 1)
      .padding(.top, 5)
    case .bar(let progress, let caption):
      BBCardioTimeBar(progress: progress, caption: Text(verbatim: caption))
    case .key(let id, let label, let accessibility, let action):
      Button(action: action) { BBCardioStepKey(Text(verbatim: label)) }
        .buttonStyle(BBPressStyle()).bbKeySound(.smallFelt)
        .accessibilityLabel(Text(verbatim: accessibility))
        .accessibilityIdentifier(id)
        .padding(.top, 5)
    case .none:
      EmptyView()
    }
  }

  // MARK: 6 · .firing

  private func firingRow(_ firing: CardioModel.Firing) -> some View {
    BBFiring(
      title: Text(verbatim: firing.title), detail: Text(verbatim: firing.detail),
      payoff: Text(verbatim: firing.payoff), countdown: Text(verbatim: firing.countdown)
    ) {
      Image(firing.art ?? "card_back").resizable().scaledToFill()
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("cardio.charging")
  }

  // MARK: 7 · .btn.cta

  private var cta: some View {
    Button(action: actions.cta) {
      HStack(spacing: 10) {
        if !model.ctaStarts { BBIcon(.check, size: 24, stroke: 3.2) }
        Text(verbatim: model.cta)
        if model.ctaStarts { BBIcon(.arrow, size: 24, stroke: 3.2) }
      }
    }
    // TASK-031: "Start timer" is the big key; once cardio has begun the key finishes (its bell) or opens the
    // confirmation, which the workbench cues at the tap (`CardioWorkbenchView.actions`).
    .buttonStyle(BBActionButtonStyle(height: 58, fontSize: 22, arrow: nil)).bbKeySound(model.ctaStarts ? .big : .none)
    .padding(.horizontal, 16)
    .accessibilityIdentifier(model.ctaStarts ? "cardio.startPause" : "cardio.done")
  }
}
