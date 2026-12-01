// SPDX-License-Identifier: AGPL-3.0-only
import CoachDirector
import DesignSystem
import OpenGymCore
import SwiftUI

enum WorkoutCopy {
  static func text(_ key: String, _ locale: Locale, _ args: CVarArg...) -> String {
    let lang = locale.language.languageCode?.identifier == "es" ? "es" : "en"
    let bundle =
      Bundle.main.path(forResource: lang, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    let format = bundle.localizedString(forKey: key, value: key, table: nil)
    return args.isEmpty ? format : String(format: format, locale: locale, arguments: args)
  }

  static func number(_ n: Double, _ locale: Locale) -> String {
    TrainingNumber.format(n)
  }

  static func clock(_ seconds: TimeInterval) -> String {
    let s = Int(max(0, seconds.rounded(.down)))
    return s >= 3600
      ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
      : String(format: "%d:%02d", s / 60, s % 60)
  }

  /// The logger header's elapsed time, always H:MM:SS with two-digit hours ("00:14:26").
  static func longClock(_ seconds: TimeInterval) -> String {
    let s = Int(max(0, seconds.rounded(.down)))
    return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
  }

  static func exercise(_ exercise: CatalogueExercise?, _ locale: Locale) -> String {
    exercise?.text(locale.language.languageCode?.identifier == "es" ? .spanish : .english).name
      ?? text("Exercise", locale)
  }
}

/// The transient view follows the director's selected form and placement; no coach is permanently pinned in the logger.
struct TrainingCoachOverlay: View {
  var inline = false
  var pinnedOvertime = false
  var protectedTopHeight: CGFloat = 0
  let nextSet: () -> Void
  let extraRest: () -> Void
  @Environment(CoachSession.self) private var coach
  @Environment(RestSession.self) private var rest
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.locale) private var locale

  var body: some View {
    if let m = coach.current {
      let overtime = [.over30, .over120, .over240].contains(m.line.scenario)
      if m.form == .interrupt && !reduceMotion && !inline {
        let savage = m.redOvertime && m.line.tier == .savage
        let kind: CoachMomentView.Kind =
          overtime
          ? (savage ? .savageOvertime : .drillOvertime)
          : m.line.scenario == .record ? .record
          : [.failure, .unwell, .shield, .saved, .lowSleep, .lowSleepRest, .lowSleepPush].contains(m.line.scenario) ? .care
          : (m.staging?.shapeVariant ?? 0) % 2 == 1 ? .speech : .shout
        // Director corners run clockwise from top-left.
        let edges: [BBInterruptPlacement.Edge] = [.topLeading, .topTrailing, .bottomTrailing, .bottomLeading]
        let placement = m.staging.map {
          BBInterruptPlacement(edge: edges[abs($0.corner) % edges.count], angle: Double($0.tiltDegrees))
        }
        TimelineView(.periodic(from: .now, by: 1)) { context in
          CoachMomentView(
            kind: kind, coach: m.line.coach.rawValue, line: m.text,
            overtime: overtime ? context.date.timeIntervalSince(rest.end ?? context.date) : nil,
            canExtend: rest.heavy && !rest.usedExtension, placement: placement,
            dismiss: coach.dismiss, nextSet: nextSet, extraRest: extraRest)
        }
        .overlay(alignment: .bottomTrailing) { CoachVoiceKey().padding(.bottom, 64) }  // TASK-013: voice off for this workout
        .id(m.line.id)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(overtime ? "logger.overtime" : "logger.coach")
        // The page now reaches the top edge; keep the moment after the logger in the accessibility order so it is
        // the frontmost element for hit-testing, as when it started under the status bar.
        .accessibilitySortPriority(-1)
      } else if inline && pinnedOvertime == (overtime && !typeSize.isAccessibilitySize)
        && (m.form == .banner || m.form == .banterBox || (reduceMotion && m.form == .interrupt))
      {
        // The portrait breaks out behind its balloon. Both use fixed face coordinates while
        // the translated copy grows down through the chest band at its natural height.
        let portrait: CGFloat = typeSize.isAccessibilitySize ? 92 : 108
        let railState =
          overtime
          ? "shout"
          : [.failure, .unwell, .shield, .saved, .lowSleep, .lowSleepRest, .lowSleepPush].contains(m.line.scenario)
            ? "care" : m.line.scenario == .record ? "proud" : "idle"
        let jaw = TrainingArt.headBounds(m.line.coach.rawValue, railState).maxY
        HStack(alignment: .bottom, spacing: 4) {
          Group {
            if overtime {
              TimelineView(.periodic(from: .now, by: 1)) { clock in
                BBOvertimeBanner(
                  message: Text(verbatim: m.text),
                  elapsed: Text(
                    verbatim: "+"
                      + WorkoutCopy.clock(clock.date.timeIntervalSince(rest.end ?? clock.date))))
              }
            } else {
              BBSpeechBalloon(
                text: Text(verbatim: m.text),
                style: m.form == .banterBox ? .mutter : .speech, tail: .leading)
            }
          }
          .rotationEffect(.degrees(typeSize.isAccessibilitySize || reduceMotion ? 0 : -1))
          Button {
            overtime ? nextSet() : coach.dismiss()
          } label: {
            Image(systemName: overtime ? "arrow.right" : "xmark").foregroundStyle(BBColor.lime).frame(width: 44, height: 44)
          }
          // TASK-031: a shared key style (lime as the default style drew it): next set = big, ✕ = back.
          .buttonStyle(BBPressStyle()).bbKeySound(overtime ? .big : .back)
          .accessibilityLabel(
            Text(verbatim: WorkoutCopy.text(overtime ? "On it. Next set" : "Close", locale))
          )
          .accessibilityIdentifier(overtime ? "logger.overtime.next" : "logger.coach.dismiss")
        }
        .padding(.leading, portrait * 0.49).padding(.top, portrait * (jaw + 0.04))
        .padding(.trailing, 3).padding(.bottom, 4)
        .frame(maxWidth: .infinity, minHeight: portrait, alignment: .bottomLeading)
        .overlay(alignment: .topTrailing) { CoachVoiceKey() }  // TASK-013: voice off for this workout
        .background(alignment: .topLeading) {
          TrainingArt.coach(m.line.coach.rawValue, railState)
            .scaledToFit().frame(width: portrait, height: portrait)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(overtime ? "logger.overtime" : "logger.coach")
      }
    }
  }
}

/// One full-screen coach moment (`BBCoachInterrupt`) with the app's art, words and keys. Pure: the logger overlay
/// feeds it from the coach director, `CoachFixture` from the mockups (`b1_coach_pop.html`, `b3_cardio_overtime.html`).
struct CoachMomentView: View {
  enum Kind: String, CaseIterable { case shout, speech, record, care, drillOvertime, savageOvertime }
  let kind: Kind
  let coach: String
  let line: String
  /// Seconds past the end of the rest (overtime kinds).
  let overtime: TimeInterval?
  let canExtend: Bool
  let placement: BBInterruptPlacement?
  let dismiss: () -> Void
  let nextSet: () -> Void
  let extraRest: () -> Void
  @Environment(\.locale) private var locale

  private func copy(_ key: String) -> String { WorkoutCopy.text(key, locale) }
  private var style: BBInterruptStyle {
    switch kind {
    case .shout, .record: .shout
    case .speech: .speech
    case .care: .care
    case .drillOvertime: .drillOvertime
    case .savageOvertime: .savageOvertime
    }
  }
  private var pose: String {
    switch kind {
    case .care: "care"
    case .record: "proud"
    default: "shout"
    }
  }

  var body: some View {
    let clock = overtime.map { "+" + WorkoutCopy.clock($0) }
    BBCoachInterrupt(
      style: style, line: line, record: kind == .record,
      sound: kind == .record ? copy("NEW PR!") : kind == .care || overtime != nil ? nil : copy("HEY!"),
      overtime: clock.map { Text(verbatim: $0) },
      overLabel: overtime == nil ? nil : Text(verbatim: copy("OVER REST")),
      shout: kind == .savageOvertime ? copy("MOVE IT!") : nil,
      placement: placement, portraitFace: TrainingArt.headBounds(coach, pose), onDismiss: dismiss
    ) {
      TrainingArt.coach(coach, pose).scaledToFit()
    } actions: {
      if overtime != nil {
        Button(action: nextSet) {
          Text(verbatim: copy("On it. Next set")).lineLimit(1).minimumScaleFactor(0.6)
        }
        // `.ot .acts .btn { height: 58px }` (b3_cardio_overtime.html).
        .buttonStyle(BBActionButtonStyle(height: 58))
        .accessibilityIdentifier("logger.overtime.next")
        if canExtend {
          Button(action: extraRest) {
            BBOvertimeMore(lead: Text(verbatim: copy("Heavy set?")), link: Text(verbatim: copy("60 more seconds")))
              .frame(minHeight: 44)
          }
          .buttonStyle(BBPressStyle()).padding(.vertical, -13)
          .accessibilityIdentifier("logger.overtime.extra")
        }
      } else {
        Button(action: dismiss) {
          BBInterruptTap(Text(verbatim: copy(kind == .record ? "Tap anywhere"
            : ["roxie", "vera"].contains(coach.lowercased()) ? "interrupt.tap.her" : "interrupt.tap.him")))
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.back).padding(.bottom, -14)
        .accessibilityIdentifier("logger.coach.dismiss")
      }
    }
  }
}

/// Normalized bottom of the faces, active joints, arrow and highlighted working area on
/// inspected production illustrations. Unmeasured art may still overlap the separate coach's torso.
enum WorkoutArtProtection {
  static func fraction(_ exerciseID: String?) -> CGFloat {
    guard let exerciseID, let slug = TrainingArt.slug(for: exerciseID) else { return 1 }
    switch slug {
    case "dumbbell_lateral_raise", "band_lateral_raise", "cable_lateral_raise",
      "kettlebell_lateral_raise":
      return 0.65
    case "barbell_curl", "ez_barbell_curl", "dumbbell_hammer_curl":
      return 0.73
    case "barbell_lying_triceps_extension", "dumbbell_lying_triceps_extension",
      "cable_lying_triceps_extension":
      return 0.77
    case "lever_front_pulldown": return 0.84
    case "barbell_incline_bench_press", "assault_bike_run": return 0.95
    case "barbell_romanian_deadlift", "dumbbell_goblet_squat", "walking_on_incline_treadmill",
      "rowing_with_rowing_machine":
      return 0.98
    default: return 1
    }
  }
}

enum WorkoutArtRegion: Hashable { case image, viewport }

private struct WorkoutArtAnchors: PreferenceKey {
  static var defaultValue: [WorkoutArtRegion: Anchor<CGRect>] { [:] }
  static func reduce(
    value: inout [WorkoutArtRegion: Anchor<CGRect>],
    nextValue: () -> [WorkoutArtRegion: Anchor<CGRect>]
  ) {
    value.merge(nextValue(), uniquingKeysWith: { _, new in new })
  }
}

extension View {
  func registerWorkoutArt(_ region: WorkoutArtRegion) -> some View {
    transformAnchorPreference(key: WorkoutArtAnchors.self, value: .bounds) { map, anchor in
      map[region] = anchor
    }
  }
  /// Resolve the art in the overlay's coordinate system on every scroll or size change.
  /// The full-screen veil may dim the picture; the coach, words and actions can enter the area below its visible face and essential movement.
  func workoutInterrupt(
    enabled: Bool, safeArtFraction: CGFloat = 1, nextSet: @escaping () -> Void,
    extraRest: @escaping () -> Void
  ) -> some View {
    overlayPreferenceValue(WorkoutArtAnchors.self) { anchors in
      WorkoutInterruptStage(
        anchors: anchors, enabled: enabled, safeArtFraction: safeArtFraction, nextSet: nextSet,
        extraRest: extraRest)
    }
  }
}

private struct WorkoutInterruptStage: View {
  let anchors: [WorkoutArtRegion: Anchor<CGRect>]
  let enabled: Bool
  let safeArtFraction: CGFloat
  let nextSet: () -> Void
  let extraRest: () -> Void
  @Environment(CoachSession.self) private var coach
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    if enabled && coach.current?.form == .interrupt && !reduceMotion {
      GeometryReader { geometry in
        let bounds = CGRect(origin: .zero, size: geometry.size)
        let viewport = anchors[.viewport].map { geometry[$0].intersection(bounds) } ?? bounds
        let visibleArt = anchors[.image].map { anchor in
          var art = geometry[anchor]
          art.size.height *= safeArtFraction
          return art.intersection(viewport)
        }
        let edge = visibleArt.flatMap { !$0.isNull && $0.height > 1 ? $0.maxY + 2 : nil } ?? 0
        let reserved = min(max(0, geometry.size.height - 230), max(0, edge))
        // The veil now covers the whole page, header and picture included (`b3_cardio_overtime.html`).
        let _ = reserved
        TrainingCoachOverlay(nextSet: nextSet, extraRest: extraRest)
      }
    }
  }
}

struct LoggerSheetHeader: View {
  let title: String
  let cancel: () -> Void
  /// b34 (O4): a drop's "↘ AFTER 100 × 8" beside the title (already localized).
  var note: String? = nil
  @Environment(\.locale) private var locale
  var body: some View {
    HStack {
      Text(verbatim: WorkoutCopy.text(title, locale)).font(BBFont.font(.display, size: 30))
        .textCase(.uppercase).accessibilityAddTraits(.isHeader)
      if let note {
        HStack(spacing: 4) {
          BBDropArrow(size: 14, stroke: 3)
          Text(verbatim: note).font(BBFont.face(.barlow(800), 13, relativeTo: .footnote)).tracking(1.3).textCase(.uppercase)
        }
        .foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.8).padding(.leading, 2)
      }
      Spacer()
      Button(action: cancel) { Image(systemName: "xmark").foregroundStyle(BBColor.lime).frame(width: 44, height: 44) }
        .buttonStyle(BBPressStyle()).bbKeySound(.back)
        .accessibilityLabel("Close")
    }
  }
}

/// "Calling it here?": what ending now means under the one-pack rule (docs/06 §5.3–5.4). From the first card
/// (`locked`, 20 %) the user takes today's pack with its `cards`; ending never voids it (founder 2026-11-30, the
/// 60 % void is gone), so `packsAtStake` is 0 and the void lines below no longer show.
///
/// With planned sets still open (`preview.logged < preview.planned`) the sheet tells what ending now counts as
/// (docs/06 §5.4 finish-fill; the watch's W17 says the same): one big "7 / 12" line from `TrainingStore.finishPreview()`,
/// a plain "5 logged, 2 counted by time" when sets are filled by session time, and one pack line — the cards the pack
/// will hold, or, in the red state the rest overtime uses, that the pack is void. Two keys (finish, keep going) and
/// the quiet unwell exit. With every planned set logged or missed the sheet stays the short one it was.
struct TrainingExitSheet: View {
  let progress: Double
  let locked: Bool
  /// Cards in today's workout pack (`TrainingSessionView.cardsGained`).
  let cards: Int
  /// Packs that ending now would void: 0 once locked, else the session's banked pack reasons.
  let packsAtStake: Int
  /// What `finish(.completed)` would do now (nil: not computed; the short sheet).
  var preview: FinishPreview? = nil
  let finish: () -> Void
  let unwell: () -> Void
  let cancel: () -> Void
  @Environment(\.locale) private var locale
  @State private var height: CGFloat = 420

  private func copy(_ key: String, _ args: CVarArg...) -> String {
    args.isEmpty ? WorkoutCopy.text(key, locale) : String(format: WorkoutCopy.text(key, locale), locale: locale, arguments: args)
  }

  /// The finish-fill view: planned sets are neither logged nor missed.
  private var open: FinishPreview? { preview.flatMap { $0.logged < $0.planned ? $0 : nil } }

  private var verdict: String {
    if locked && cards > 0 {
      return WorkoutCopy.text(cards == 1 ? "You take today's pack with 1 card." : "You take today's pack with %@ cards.",
                              locale, String(cards))
    }
    switch packsAtStake {
    case 0: return WorkoutCopy.text("Your completed sets will stay in your log.", locale)
    case 1: return WorkoutCopy.text("End now and today's pack is void. At 60% it's yours.", locale)
    default: return WorkoutCopy.text("End now and today's packs are void. At 60% they're yours.", locale)
    }
  }

  var body: some View {
    if let open {
      counted(open)
    } else {
      ScrollView {
        VStack(alignment: .leading, spacing: 15) {
          LoggerSheetHeader(
            title: progress >= 1 ? "Ready to finish?" : "Calling it here?", cancel: cancel)
          Text(verbatim: verdict)
            .font(BBFont.body)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("logger.exit.verdict")
          // TASK-031: finishing for real is a signature moment (`.workoutFinished`, its bell): no click as well.
          BBPrimaryButton(progress >= 1 ? "Finish workout" : "End workout", action: finish)
            .bbKeySound(.none)
            .accessibilityIdentifier("logger.exit.finish")
          BBOutlinedButton("Not feeling right? End early and keep your cards", action: unwell)
            .bbKeySound(.none)
            .accessibilityIdentifier("logger.exit.unwell")
          Button(action: cancel) { Text("Keep training").foregroundStyle(BBColor.lime) }.font(BBFont.balloon)
            .buttonStyle(BBPressStyle()).bbKeySound(.back)
            .frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("logger.exit.cancel")
        }.padding(18)
      }.foregroundStyle(BBColor.text).background(BBColor.background)
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
  }

  // MARK: The finish-fill sheet

  private static let voidFill = Color(bbRGB: 0x220707)

  private func counted(_ p: FinishPreview) -> some View {
    let void = p.voidPack
    return ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        LoggerSheetHeader(title: "Finish now?", cancel: cancel)
        number(p, void: void).padding(.top, 2)
        pack(p, void: void).padding(.top, 16)
        VStack(spacing: 12) {
          Button(action: finish) { Text(verbatim: copy(void ? "End workout" : "Finish workout")).lineLimit(1) }
            .buttonStyle(BBActionButtonStyle(height: 56, fontSize: 22, arrow: nil, fill: void ? BBColor.red : BBColor.lime))
            .bbKeySound(.none)
            .accessibilityIdentifier("logger.exit.finish")
          Button(action: cancel) { Text(verbatim: copy("Keep training")) }
            .buttonStyle(BBButtonStyle(ghost: .init(height: 48, fontSize: 18))).bbKeySound(.back)
            .accessibilityIdentifier("logger.exit.cancel")
          Button(action: unwell) {
            BBBail(lead: Text(verbatim: copy("Not feeling right?")), link: Text(verbatim: copy("End early and keep your cards")))
              .frame(maxWidth: .infinity, minHeight: 30)
          }
          .buttonStyle(BBPressStyle()).bbKeySound(.none)
          .accessibilityIdentifier("logger.exit.unwell")
        }
        .padding(.top, 22)
      }
      .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 8)
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
    .scrollBounceBehavior(.basedOnSize)
    .foregroundStyle(BBColor.text)
    .background(alignment: .top) {
      // The rest overtime's red (`BBRestBar` over: `#220707`, red edge), here as the sheet's top rule.
      if void { BBColor.red.frame(height: 3) }
    }
    .presentationBackground(void ? Self.voidFill : BBColor.background)
    .presentationDetents([.height(height + 12), .large]).presentationDragIndicator(.visible)
    .accessibilityElement(children: .contain).accessibilityIdentifier(void ? "logger.exit.void" : "logger.exit.open")
  }

  /// "SETS THAT COUNT" over "7 / 12", and "5 logged, 2 counted by time" when the time fills sets.
  private func number(_ p: FinishPreview, void: Bool) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: copy("Sets that count"))
        .font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.14).textCase(.uppercase)
        .foregroundStyle(void ? BBColor.rose : BBColor.dim)
      HStack(alignment: .lastTextBaseline, spacing: 8) {
        Text(verbatim: TrainingNumber.count(p.counted))
          .font(BBFont.face(.anton, 84, relativeTo: .largeTitle)).monospacedDigit()
          .foregroundStyle(void ? BBColor.text : BBColor.lime)
        Text(verbatim: "/ " + TrainingNumber.count(p.planned))
          .font(BBFont.face(.anton, 40, relativeTo: .largeTitle)).monospacedDigit()
          .foregroundStyle(BBColor.dim)
      }
      .lineLimit(1).minimumScaleFactor(0.6)
      // Anton's line box is far taller than its figures: pull the neighbours in to the ink.
      .padding(.top, -14).padding(.bottom, -20)
      if p.filled > 0 {
        Text(verbatim: copy("%@ logged, %@ counted by time", TrainingNumber.count(p.logged), TrainingNumber.count(p.filled)))
          .font(BBFont.face(.barlow(700), 17, relativeTo: .body)).foregroundStyle(BBColor.soft)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("logger.exit.byTime")
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(Text(verbatim: copy("%@ of %@ sets count", TrainingNumber.count(p.counted), TrainingNumber.count(p.planned))
      + (p.filled > 0 ? ". " + copy("%@ logged, %@ counted by time", TrainingNumber.count(p.logged), TrainingNumber.count(p.filled)) : "")))
    .accessibilityIdentifier("logger.exit.count")
  }

  /// Today's pack: the wrapper with its card count and "TODAY'S PACK · 2 OF 3 CARDS", or "PACK VOID" in red.
  private func pack(_ p: FinishPreview, void: Bool) -> some View {
    let line = void ? copy("Pack void") : p.cards == 0 ? copy("Today's pack · no cards yet")
      : copy("Today's pack · %@ of 3 cards", String(p.cards))
    return HStack(spacing: 14) {
      BBPackMeter(image: Image("pack_standard"), count: void ? 0 : p.cards, secured: p.cards >= 1, size: 40)
        .saturation(void ? 0 : 1).opacity(void ? 0.55 : 1)
        .overlay {
          if void { BBMarkIcon(.cross, size: 30, stroke: 3.4).foregroundStyle(BBColor.red) }
        }
        .padding(.trailing, 4)
      VStack(alignment: .leading, spacing: 3) {
        Text(verbatim: line)
          .font(BBFont.face(.barlow(800), 16, relativeTo: .subheadline)).tracking(16 * 0.06).textCase(.uppercase)
          .foregroundStyle(void ? BBColor.red : BBColor.text)
        if void {
          Text(verbatim: copy("End now and today's pack is void. At 60% it's yours."))
            .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.soft)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 14).padding(.vertical, 12)
    .bbBox(16, fill: void ? Color(bbRGB: 0x2E0A0A) : Color(bbRGB: 0x12160A),
           border: void ? BBColor.red : Color(bbRGB: 0x3D5200), width: 2, dash: void ? nil : [6, 4])
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("logger.exit.pack")
  }
}

/// The coach's quiet line in the logger: ONE compact row floating over the top of the page (it never pushes the
/// set table down). Banter is a `.balloon.mutter` with the coach's face and goes away by itself; CHILL overtime
/// keeps its paper banner with the next-set key until the user moves on.
struct LoggerCoachLine: View {
  let nextSet: () -> Void
  @Environment(CoachSession.self) private var coach
  @Environment(RestSession.self) private var rest
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale

  var body: some View {
    if let m = coach.current,
      m.form == .banner || m.form == .banterBox || (reduceMotion && m.form == .interrupt)
    {
      let overtime = [.over30, .over120, .over240].contains(m.line.scenario)
      Group {
        if overtime {
          // CHILL overtime is drawn by `LoggerChillBanner` over the header (`b6_week_chill.html`).
          EmptyView()
        } else {
          Button(action: coach.dismiss) {
            LoggerCoachBubble(coach: m.line.coach.rawValue, text: m.text)
          }
          .buttonStyle(BBPressStyle()).bbKeySound(.back)
          .accessibilityLabel(Text(verbatim: m.text))
          .accessibilityHint(Text(verbatim: WorkoutCopy.text("Close", locale)))
          .accessibilityIdentifier("logger.coach.dismiss")
          .task(id: m.line.id) {
            // Banter is not a task: it leaves on its own after a short read. A time-out is not the user waving
            // the coach off, so it ends the presentation instead of dismissing it: `dismiss()` would start the
            // director's 90 s silence and swallow the overtime line that follows a short rest. A spoken line stays
            // until its clip is over (`CoachSession.showTime`).
            try? await Task.sleep(for: .seconds(coach.showTime(m)))
            if !Task.isCancelled, coach.current?.line.id == m.line.id { coach.endPresentation() }
          }
        }
      }
      .transition(BBMotion.transition(reduceMotion: reduceMotion))
      .id(m.line.id)
    }
  }
}

/// CHILL overtime (`.chillbar`, `b6_week_chill.html`): the coach's face and a care balloon — no veil. Tapping it starts
/// the next set. VOICE-003 (2026-11-30): it sits in the coach's row under the logger's header (it used to float across
/// the header and covered its keys while the line was spoken).
struct LoggerChillBanner: View {
  let nextSet: () -> Void
  @Environment(CoachSession.self) private var coach
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale

  var body: some View {
    if let m = coach.current, [.over30, .over120, .over240].contains(m.line.scenario),
      m.form == .banner || m.form == .banterBox || (reduceMotion && m.form == .interrupt)
    {
      LoggerChillBannerFace(coach: m.line.coach.rawValue, line: m.text, nextSet: nextSet)
        .transition(BBMotion.transition(reduceMotion: reduceMotion))
        .id(m.line.id)
    }
  }
}

/// The pure CHILL banner (the logger and `LoggerFixture` both draw it).
struct LoggerChillBannerFace: View {
  let coach: String
  let line: String
  let nextSet: () -> Void
  @Environment(\.locale) private var locale
  var body: some View {
    ZStack {
      Button(action: nextSet) {
        BBChillBar(face: TrainingArt.coach(coach, "avatar"), line: line)
      }
      // TASK-031: the CHILL overtime card's one action (start the next set), as the louder tiers' big key.
      .buttonStyle(BBPressStyle()).bbKeySound(.big)
      .accessibilityLabel(Text(verbatim: line))
      .accessibilityHint(Text(verbatim: WorkoutCopy.text("On it. Next set", locale)))
      .accessibilityIdentifier("logger.overtime.next")
    }
    .padding(.horizontal, 10).padding(.top, 12)
    .accessibilityElement(children: .contain).accessibilityIdentifier("logger.overtime")
  }
}

/// One compact mutter row: the coach's face (the Live Activity avatar) and a dashed `.balloon.mutter`.
struct LoggerCoachBubble: View {
  let coach: String
  let text: String
  var body: some View {
    HStack(spacing: 6) {
      TrainingArt.coach(coach, "avatar").scaledToFill().frame(width: 30, height: 30)
        .background(BBColor.lime).clipShape(Circle())
        .overlay { Circle().strokeBorder(BBColor.ink, lineWidth: 2) }
        .accessibilityHidden(true)
      BBSpeechBalloon(text: Text(verbatim: text), style: .mutter)
        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
