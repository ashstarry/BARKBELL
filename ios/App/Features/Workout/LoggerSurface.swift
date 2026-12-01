// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// Whether the logger's clocks tick or show one fixed instant (screen fixtures and comparisons).
enum LoggerClock: Equatable {
  case live
  case frozen(Date)
}

private struct LoggerClockKey: EnvironmentKey {
  static let defaultValue = LoggerClock.live
}

extension EnvironmentValues {
  var loggerClock: LoggerClock {
    get { self[LoggerClockKey.self] }
    set { self[LoggerClockKey.self] = newValue }
  }
}

/// Re-renders its content every second, or once at the frozen instant.
struct LoggerTick<Content: View>: View {
  @Environment(\.loggerClock) private var clock
  @ViewBuilder let content: (Date) -> Content
  var body: some View {
    switch clock {
    case .frozen(let date): content(date)
    case .live: TimelineView(.periodic(from: .now, by: 1)) { content(AppClock.app($0.date)) }
    }
  }
}

/// Every user action of the logger screen. The host owns the store, sheets and coach.
struct LoggerActions {
  var exercises: () -> Void = {}
  var finish: () -> Void = {}
  var detail: () -> Void = {}
  var swap: () -> Void = {}
  var edit: (UUID, LoggerEditField) -> Void = { _, _ in }
  var tick: (UUID) -> Void = { _ in }
  /// Takes back the most recently logged set (only offered on the row whose `undoable` is true).
  var undo: (UUID) -> Void = { _ in }
  var addSet: () -> Void = {}
  var missed: () -> Void = {}
  var note: () -> Void = {}
  var next: (LoggerModel.Next) -> Void = { _ in }
  var lessRest: () -> Void = {}
  var moreRest: () -> Void = {}
  var startNext: () -> Void = {}
  var unwell: () -> Void = {}
  /// TASK-027: the header's pause key, and RESUME (the same key, or a tap on the paused bar).
  var pause: () -> Void = {}
  var resume: () -> Void = {}
  /// TASK-027: "ALL SETS DONE" on the exercise card.
  var logRemaining: () -> Void = {}
  /// Mock-up b21: the picture's arrows and a sideways swipe on it select this exercise of the workout.
  var goTo: (UUID) -> Void = { _ in }
  /// Mock-up b21: at an exercise's end, the pinned slot's NEXT UP (the key, the line over the rest clock, a tap on
  /// that clock): the rest ends and the next exercise (or the cardio finisher) begins.
  var moveOn: (LoggerModel.Next) -> Void = { _ in }
  /// b34: the A1 / A2 tag on the picture (offers splitting the pair for today).
  var split: () -> Void = {}
  /// b34: "Add a drop?" under the exercise's last set (its row).
  var addDrop: (UUID) -> Void = { _ in }
  /// b34: the open drop's chip in the strip: the number sheet for it (its set row).
  var editDrop: (UUID) -> Void = { _ in }
  /// b34: the strip's tick: logs the row's open drop with the suggested numbers.
  var logDrop: (UUID) -> Void = { _ in }
}

/// Screen 09, the strength logger, laid out from `b1_training.html` (right phone) and `v2.css`.
/// Element numbers refer to `ios/build/ui/09_logger/INVENTORY.md`.
struct LoggerSurface<Coach: View>: View {
  let model: LoggerModel
  let actions: LoggerActions
  @ViewBuilder let coach: () -> Coach
  @Environment(\.locale) private var locale
  @Environment(\.loggerClock) private var clock
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// Height of the low-sleep tag taped over the header rule (0 when there is none).
  @State private var sleepTagHeight: CGFloat = 0
  /// Taps on checks that cannot be taken back: each one shakes that check (the rule is felt, not explained).
  @State private var refusals: [UUID: Int] = [:]
  /// A coach line (or a rest tip) is showing in the row it shares with the pack strip.
  @State private var coachOnStage = false
  /// What the pack strip is showing. It follows the model, but not while the coach's line covers the strip: a card
  /// that came meanwhile lights up once the line has left and the strip is back (founder, 2026-11-29: "let the coach
  /// finish, then light the card; nothing says when it must light").
  @State private var shownStrip: PackStrip?
  private var liveStrip: PackStrip {
    PackStrip(cards: model.packCards, progress: model.packProgress, secured: model.packSecured, pips: model.pips)
  }
  private var strip: PackStrip { shownStrip ?? liveStrip }

  var body: some View {
    VStack(spacing: 0) {
      // Above the scrolling page so the low-sleep tag taped across the header's rule is not covered.
      header.zIndex(1)
      ScrollView {
        VStack(spacing: 9) {
          // Device report 2026-11-29: the coach's head and line share this row with the pack strip and sat on top
          // of it. While a line is up the strip steps aside; it is back the moment the line leaves.
          packs.padding(.top, 10)
            .opacity(coachOnStage ? 0 : 1).animation(.easeOut(duration: 0.16), value: coachOnStage)
            .accessibilityHidden(coachOnStage)
          exerciseCard
          slot
        }
        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 9)
      }
      .scrollBounceBehavior(.basedOnSize)
      .mask {
        // Content that scrolls under the pinned bar fades out instead of being cut on a hard line.
        VStack(spacing: 0) {
          Color.black
          LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 10)
        }
      }
      .registerWorkoutArt(.viewport)
      .overlay(alignment: .top) {
        coach().padding(.horizontal, 12).padding(.top, 6)
          // Taller than its own padding: a line (or a tip) is on screen.
          .background(GeometryReader { g in Color.clear.preference(key: CoachStageKey.self, value: g.size.height > 14) })
      }
      .onPreferenceChange(CoachStageKey.self) { coachOnStage = $0 }
      // The strip takes the model's new numbers a moment later, and only with no line over it: 0.2 s lets the line's
      // arrival be known first, and lets the strip fade back in before its card lights.
      .task(id: "\(model.packCards)-\(model.packProgress)-\(model.packSecured)-\(coachOnStage)") {
        guard shownStrip != nil else { shownStrip = liveStrip; return }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled, !coachOnStage else { return }
        shownStrip = liveStrip
      }
      bottom
      Button(action: actions.unwell) {
        BBBail(lead: Text(verbatim: copy("Not feeling right?")), link: Text(verbatim: copy("End early and keep your cards")))
          .frame(maxWidth: .infinity, minHeight: 17)
      }
      .buttonStyle(BBPressStyle()).padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 18)
      .bbHitArea(width: 300, height: 17)
      .accessibilityIdentifier("logger.unwell")
    }
    .ignoresSafeArea(.container, edges: .bottom)
    .foregroundStyle(BBColor.text)
  }

  private func copy(_ key: String, _ args: CVarArg...) -> String {
    args.isEmpty ? WorkoutCopy.text(key, locale) : String(format: WorkoutCopy.text(key, locale), locale: locale, arguments: args)
  }

  // MARK: 1 · .lhead

  private var header: some View {
    HStack(spacing: 10) {
      Button(action: actions.exercises) { BBIconButtonFace(.down) }
        // b24: which exercise this is, on the key that lists them all.
        .overlay(alignment: .bottomTrailing) {
          if model.steps.count > 1 { LoggerStepBadge(steps: model.steps).offset(x: 1, y: 6) }
        }
        .buttonStyle(BBPressStyle())
        .accessibilityLabel(Text(verbatim: copy("Workout exercises"))).accessibilityIdentifier("logger.exercises")
        .accessibilityValue(Text(verbatim: model.steps.count > 1 ? String(
          format: copy("Exercise %@ of %@, show all"), locale: locale, String(model.steps.index), String(model.steps.count)) : ""))
      LoggerTick { now in
        BBWorkoutClock(
          time: Text(verbatim: WorkoutCopy.longClock(model.activeSeconds(now))),
          summary: Text(verbatim: model.summary))
        .opacity(model.paused ? 0.55 : 1)
      }
      // TASK-027: the pause key (always there while the workout is live). It sits after the spacer, so it keeps its
      // place whatever the summary line's length: a key that moves under the thumb gets missed.
      Spacer(minLength: 0)
      // The coach's voice for this workout (mock-up b14, founder decision 2026-11-28): left of pause, always there.
      LoggerVoiceKey().padding(.trailing, -4)
      Button(action: model.paused ? actions.resume : actions.pause) {
        BBIcon(model.paused ? .play : .pause, size: 18, stroke: 2.8)
          .foregroundStyle(model.paused ? BBColor.ink : BBColor.steel)
          .frame(width: 34, height: 34)
          .bbBox(11, fill: model.paused ? BBColor.lime : BBColor.card, border: model.paused ? BBColor.ink : BBColor.line, width: 2)
          .bbHitArea(width: 34, height: 34)
      }
      // TASK-031: pause and resume are small keys felt in the hand (used mid-set, phone often on silent).
      .buttonStyle(BBPressStyle()).bbKeySound(.smallFelt)
      .accessibilityLabel(Text(verbatim: copy(model.paused ? "Resume workout" : "Pause workout")))
      .accessibilityIdentifier(model.paused ? "logger.resume" : "logger.pause")
      LiveWatchMark()
      Button(action: actions.finish) { Text(verbatim: copy("Finish")) }
        // TASK-031: FINISH only opens its confirmation: the big key's click, lit or not.
        .buttonStyle(BBButtonStyle(ghost: .init(height: 38, fontSize: 15, expands: false, lit: model.finishLit))).bbKeySound(.big)
        .fixedSize()
        .accessibilityIdentifier("logger.finish")
    }
    .frame(minHeight: 39)
    // On a train-lighter day the tag below rides 11 pt over the rule; the header grows by what the tag would
    // otherwise cover (its height − 11 pt below the rule − the 10 pt gap + 2 pt air), so it never sits on the
    // summary line at any text size or language.
    .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 10 + max(0, sleepTagHeight - 19))
    .overlay(alignment: .bottom) { Color(bbRGB: 0x1E1E26).frame(height: 1.5) }
    .padding(.bottom, 1.5)
    // "25 % lighter today" (`docs/05` §8.5): taped across the header's bottom rule on a train-lighter day.
    .overlay(alignment: .bottom) {
      LowSleepLoggerTag(day: model.startedAt).offset(y: 11).allowsHitTesting(false)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sleepTagHeight = $0 }
    }
  }

  // MARK: 3 · .packs

  // One story since the one-pack rule (docs/06 §5.3): today's pack filling up. Each tick is one card of the pack,
  // lit once that card is in; the pack counts its cards and turns its sticker lime from the 60 % lock.
  private var packs: some View {
    HStack(spacing: 10) {
      BBPackMeter(image: Image("pack_standard"), count: strip.cards, secured: strip.secured)
      BBTrack(
        progress: strip.progress,
        ticks: LoggerModel.milestones.enumerated().map { (min($1, 0.99), $0 < strip.cards) }, marks: .cards)
      HStack(spacing: 5) {
        ForEach(strip.pips) { pip in
          BBCardPip(isActive: pip.live, label: Text(verbatim: "")) {
            Image(pip.art ?? "card_back").resizable().scaledToFill()
          }
        }
      }
    }
    .frame(height: 34)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      copy("Today's pack: %@ of 3 cards, %@ percent", String(model.packCards),
           String(Int((min(1, max(0, model.packProgress)) * 100).rounded()))))
    .accessibilityHint(copy("A card is added at 25, 60 and 100 percent. From 60 percent the pack is yours."))
    .accessibilityValue(model.packSecured ? copy("Locked in") : "")
    .accessibilityIdentifier("logger.packProgress")
  }

  // MARK: 4 · .darkcard.lift2

  private var exerciseCard: some View {
    VStack(spacing: 0) {
      hero
      namebar
      table.padding(.horizontal, 12).padding(.top, 2)
      rowLinks.padding(.horizontal, 12)
    }
    .padding(.bottom, 8)
    .bbDarkCard()
  }

  private var hero: some View {
    BBHero(TrainingArt.exercise(model.exerciseID), drifts: clock == .live && !reduceMotion) {
      ZStack(alignment: .topLeading) {
        if let sound = model.sound {
          let pr = sound == "NEW PR!"
          BBSoundWord(Text(verbatim: copy(sound)), size: pr ? 34 : 27, angle: -11)
            .padding(.leading, 8).padding(.top, 6)
            .transition(BBMotion.transition(reduceMotion: reduceMotion))
            .id(sound + String(model.shakes))
        }
        if !model.finished {
          BBCue(lines: model.cueLines)
            .frame(maxWidth: .infinity, alignment: .topTrailing)
            .padding(.trailing, 8).padding(.top, 78)
        }
        HStack(spacing: 0) {
          BBTally(
            done: model.tallyDone, total: model.tallyTotal,
            label: Text(verbatim: copy("%@ of %@", String(model.tallyDone), String(model.tallyTotal)))
          )
          .overlay(alignment: .trailing) {
            // Notes: "all sets done: the tally gets a DONE stamp".
            if model.finished {
              BBStamp(Text(verbatim: copy("DONE.")))
                .background(BBColor.paper.opacity(0.85))
                .rotationEffect(.degrees(-6))
                .fixedSize().offset(x: 70, y: -10)
                .transition(BBMotion.transition(reduceMotion: reduceMotion))
            }
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(verbatim: copy("%@ of %@", String(model.tallyDone), String(model.tallyTotal))))
          // b34: a superset member's A1 / A2 tag rides on the picture by the tally (past the DONE stamp).
          if let tag = model.pairTag { pairTag(tag).padding(.leading, model.finished ? 84 : 12) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.leading, 6).padding(.bottom, 6)
      }
    }
    .registerWorkoutArt(.image)
    .bbShake(trigger: reduceMotion ? 0 : model.shakes)
    // Mock-up b21: a sideways swipe on the picture steps like the arrows (left: the next exercise). Simultaneous, so
    // the page's vertical scroll is never held up; only a clearly sideways swipe counts.
    .simultaneousGesture(
      DragGesture(minimumDistance: 24).onEnded { drag in
        let dx = drag.translation.width, dy = drag.translation.height
        guard abs(dx) >= 60, abs(dx) > abs(dy) * 1.8 else { return }
        guard let target = dx < 0 ? model.steps.next : model.steps.previous else { return }
        keyPress(.small)
        actions.goTo(target)
      })
    .overlay {
      if model.steps.count > 1 {
        LoggerExerciseSteps(steps: model.steps, goTo: actions.goTo, copy: { copy($0) })
      }
    }
    .accessibilityElement(children: .contain)
  }

  private var namebar: some View {
    HStack(alignment: .center, spacing: 8) {
      Button(action: actions.detail) {
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .firstTextBaseline, spacing: 7) {
            name.lineLimit(1).fixedSize()
            muscles.lineLimit(1).fixedSize()
          }
          VStack(alignment: .leading, spacing: 2) {
            name.lineLimit(2).fixedSize(horizontal: false, vertical: true)
            muscles.lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(BBPressStyle()).accessibilityElement(children: .combine).accessibilityIdentifier("logger.detail")
      Button(action: actions.swap) { BBIconButtonFace(.swap, width: 36, height: 34) }
        .buttonStyle(BBPressStyle())
        .accessibilityLabel(Text(verbatim: copy("Swap exercise"))).accessibilityIdentifier("logger.swap")
    }
    .padding(.horizontal, 12).padding(.top, 6)
  }
  private var name: some View {
    Text(verbatim: model.name).font(BBFont.face(.anton, 21, relativeTo: .title3)).tracking(0.21)
      .textCase(.uppercase).foregroundStyle(BBColor.text)
  }
  private var muscles: some View {
    Text(verbatim: model.muscles).font(BBFont.face(.barlow(800), 13, relativeTo: .footnote)).tracking(0.78)
      .textCase(.uppercase).foregroundStyle(BBColor.coral).offset(y: -2)
  }

  /// b34: the ink "A1" tag (a risky pair adds the yellow "!"); a tap offers splitting the pair for today.
  private func pairTag(_ tag: String) -> some View {
    Button(action: actions.split) {
      HStack(spacing: 3) {
        BBPairTag(Text(verbatim: tag)).offset(y: -1)
        if model.pairRisky { BBPairRiskMark().offset(y: 1.5) }
      }
      .bbHitArea(width: 40, height: 26)
    }
    .buttonStyle(BBPressStyle()).bbKeySound(.small)
    .accessibilityLabel(Text(verbatim: tag)).accessibilityHint(Text(verbatim: copy("logger.superset.split")))
    .accessibilityIdentifier("logger.superset.tag")
  }

  // MARK: 6 · table.sets

  private var table: some View {
    VStack(spacing: 5) {
      BBSetsColumns {
        ForEach([copy("Set"), copy("Last"), model.unitHeader, copy(model.timed ? "Sec" : "Reps"), ""], id: \.self) {
          Text(verbatim: $0)
        }
      }
      .font(BBFont.face(.barlow(800), 12, relativeTo: .caption)).tracking(1.68).textCase(.uppercase)
      .foregroundStyle(BBColor.mute).lineLimit(1).minimumScaleFactor(0.8)
      .accessibilityHidden(true)
      ForEach(model.rows) { row in
        setRow(row)
        // b34: the set row is never touched; its drops hang under it on a thin strip (3 pt below the row).
        if let strip = row.strip { dropStrip(row, strip).padding(.top, -2) }
      }
    }
    .padding(.vertical, 5)
  }

  @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 40
  /// Mock-up b21: the swipe on the picture clicks like the arrows (small).
  @Environment(\.bbKeyPress) private var keyPress

  private func setRow(_ row: LoggerModel.Row) -> some View {
    let current = row.state == .current
    let open = current || row.state == .pending
    return BBSetsColumns(height: rowHeight) {
      BBBadge(Text(verbatim: row.badge), warm: row.warm)
      Group {
        if row.pr {
          BBSoundWord(Text(verbatim: copy("NEW PR!")), size: 18, angle: -7)
        } else {
          Text(verbatim: row.last).font(BBFont.face(.mono(600), 13, relativeTo: .footnote))
            .foregroundStyle(BBColor.mute).lineLimit(1).minimumScaleFactor(0.75)
        }
      }
      Button {
        actions.edit(row.id, .weight)
      } label: {
        BBCell(
          Text(verbatim: row.weight),
          tone: current && !model.timed ? .active : row.pr ? .lime : row.state == .pending ? .dim : .normal)
      }
      .buttonStyle(BBPressStyle()).disabled(!open || model.timed)
      .accessibilityLabel(Text(verbatim: copy("Weight"))).accessibilityValue(Text(verbatim: row.weight))
      .accessibilityIdentifier(current ? "logger.weight" : "logger.weight.\(row.index)")
      Button {
        actions.edit(row.id, .reps)
      } label: {
        BBCell(Text(verbatim: row.reps), tone: row.state == .pending ? .dim : .normal, small: true)
      }
      .buttonStyle(BBPressStyle()).disabled(!open)
      .accessibilityLabel(Text(verbatim: copy("Reps"))).accessibilityValue(Text(verbatim: row.reps))
      .accessibilityIdentifier(current ? "logger.reps" : "logger.reps.\(row.index)")
      Button {
        // An open row logs; the latest logged row un-checks (undo); any older check only shakes.
        if open { actions.tick(row.id) } else if row.undoable { actions.undo(row.id) } else { refusals[row.id, default: 0] += 1 }
      } label: {
        BBDone(row.state == .logged ? .logged : row.state == .missed ? .missed : .todo)
          .bbShake(trigger: refusals[row.id, default: 0])
          // TASK-025: the tick pops when the set is logged.
          .modifier(LoggedPop(logged: row.state == .logged || row.state == .missed, kind: .tick))
          .bbHitArea(width: 42, height: 36)
      }
      // TASK-031: the check logs the set (its clink, `.setLogged`: no click as well); on the latest logged set it
      // takes it back (back); an older check only shakes (a small key).
      // DECISION: undo = back, the refused older check = small.
      .buttonStyle(BBPressStyle()).bbKeySound(open ? .none : row.undoable ? .back : .small)
      .accessibilityLabel(
        Text(verbatim: copy(row.undoable ? "Undo this set" : row.state == .missed ? "Set missed" : open ? "Log this set" : "Set logged"))
      )
      .accessibilityRemoveTraits(open || row.undoable ? [] : .isButton)
      .accessibilityIdentifier(current ? "logger.nextSet" : row.undoable ? "logger.undo" : "logger.set.\(row.index)")
      .contextMenu {
        if current {
          Button(copy("Set intensity")) { actions.edit(row.id, .rpe) }.accessibilityIdentifier("logger.rpe")
        }
      }
    }
    .bbCurrentRow(current)
    // TASK-025: the row answers the tick with a lime flash.
    .modifier(LoggedPop(logged: row.state == .logged || row.state == .missed, kind: .row))
  }

  @ScaledMetric(relativeTo: .body) private var stripHeight: CGFloat = 28
  @State private var stripRefusals = 0

  /// b34 (`.dstrip`): the drops under a set: from the second column to the table's end, joined to the row's badge.
  private func dropStrip(_ row: LoggerModel.Row, _ strip: LoggerModel.DropStrip) -> some View {
    GeometryReader { box in
      let column = box.size.width * BBSetsColumns.fractions[0]
      ZStack(alignment: .topLeading) {
        // The badge's bottom is 8 pt above the strip (row 40, badge 30 centred, strip 3 pt below the row).
        BBDropChainJoint(from: CGPoint(x: column / 2, y: -(rowHeight - 30 * rowHeight / 40) / 2 - 3),
                         to: CGPoint(x: column, y: box.size.height / 2))
          .stroke(Color(bbRGB: 0x4A4B58), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
          .accessibilityHidden(true)
        BBDropChain(planned: strip.planned) {
          ForEach(Array(strip.chips.enumerated()), id: \.offset) { _, chip in
            switch chip.state {
            case .active:
              Button { actions.editDrop(row.id) } label: { BBDropChainChip(Text(verbatim: chip.text), state: .active) }
                .buttonStyle(BBPressStyle()).bbKeySound(.small)
                .accessibilityLabel(Text(verbatim: chip.label)).accessibilityIdentifier("logger.drop.edit")
            case .done:
              BBDropChainChip(Text(verbatim: chip.text), state: .done).accessibilityLabel(Text(verbatim: chip.label))
            case .waiting:
              BBDropChainChip(Text(verbatim: chip.text), state: .waiting).accessibilityLabel(Text(verbatim: chip.label))
            }
          }
        } tail: {
          switch strip.tail {
          case .planned:
            BBDropChainLabel(Text(verbatim: strip.label))
          case .tick:
            Button { actions.logDrop(row.id) } label: { BBDropChainTick(logged: false).bbHitArea(width: 42, height: 22) }
              // The drop's clink is its sound, as a set's check.
              .buttonStyle(BBPressStyle()).bbKeySound(.none)
              .accessibilityLabel(Text(verbatim: copy("logger.drop.log.a11y"))).accessibilityIdentifier("logger.drop.log")
          case .ticked:
            Button {
              if strip.undoable { actions.undo(row.id) } else { stripRefusals += 1 }
            } label: {
              BBDropChainTick(logged: true).bbShake(trigger: stripRefusals).bbHitArea(width: 42, height: 22)
            }
            .buttonStyle(BBPressStyle()).bbKeySound(strip.undoable ? .back : .small)
            .accessibilityLabel(Text(verbatim: copy(strip.undoable ? "Undo this set" : "Set logged")))
            .accessibilityRemoveTraits(strip.undoable ? [] : .isButton)
            .accessibilityIdentifier(strip.undoable ? "logger.drop.undo" : "logger.drop.done")
          }
        }
        .frame(width: max(0, box.size.width - column))
        .offset(x: column)
      }
    }
    .frame(height: stripHeight)
    .accessibilityElement(children: .contain)
  }

  // MARK: 7 · .rowlinks

  private var rowLinks: some View {
    let links = Group {
      Button(action: actions.addSet) {
        Text(verbatim: "+ " + copy("Add set")).textCase(.uppercase).foregroundStyle(BBColor.lime)
          .bbHitArea(width: 60, height: 17)
      }
      .buttonStyle(BBPressStyle()).accessibilityIdentifier("logger.addSet")
      // 2026-11-30 (founder, 15 Pro): once every set is ticked, "Missed a set" has nothing left to mark, so the quiet
      // "Add a drop?" chip takes its place in this line instead of a line of its own under it (it was cut by the
      // screen's edge). Only then; before that this slot stays "Missed a set".
      if model.currentRow == nil, let offer = model.dropOffer {
        Button { actions.addDrop(offer.rowID) } label: { BBDropOfferChip(Text(verbatim: offer.short), compact: true) }
          .buttonStyle(BBPressStyle()).bbKeySound(.small)
          .frame(height: 17).offset(y: -1)
          .accessibilityIdentifier("logger.drop.offer")
      } else {
        Button(action: actions.missed) {
          Text(verbatim: copy("Missed a set")).textCase(.uppercase).foregroundStyle(BBColor.dim)
            .bbHitArea(width: 60, height: 17)
        }
        .buttonStyle(BBPressStyle()).disabled(model.currentRow == nil).accessibilityIdentifier("logger.fail")
      }
    }
    let note = Button(action: actions.note) {
      BBNote(Text(verbatim: model.note.isEmpty ? copy("Pin a note") : model.note), empty: model.note.isEmpty)
        .fixedSize().bbHitArea(width: 80, height: 28)
    }
    .buttonStyle(BBPressStyle()).accessibilityIdentifier("logger.note")
    return VStack(alignment: .leading, spacing: 2) {
      footerLinks(links, note)
      // TASK-027: one quiet key logs every planned set still open, as planned (no rest clock; one undo).
      if model.setsLeft > 0 {
        Button(action: actions.logRemaining) {
          HStack(spacing: 5) {
            BBIcon(.check, size: 14, stroke: 2.6)
            Text(verbatim: batchTitle).textCase(.uppercase)
          }
          .foregroundStyle(BBColor.steel).bbHitArea(width: 60, height: 17)
        }
        // TASK-031: logs the sets left: the clink is its sound.
        .buttonStyle(BBPressStyle()).bbKeySound(.none)
        .accessibilityHint(Text(verbatim: copy("Logs the sets left as planned")))
        .accessibilityIdentifier("logger.allSets")
      }
    }
    .font(BBFont.face(.barlow(700), 14, relativeTo: .subheadline)).tracking(0.84)
    .padding(.horizontal, 4).padding(.vertical, 2)
  }

  private func footerLinks<Links: View, Note: View>(_ links: Links, _ note: Note) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 18) {
        links
        Spacer(minLength: 0)
        note.padding(.top, -2)
      }
      HStack(spacing: 10) {
        links
        Spacer(minLength: 0)
        note.padding(.top, -2)
      }
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 18) { links }
        note
      }
    }
    .frame(minHeight: 27)
  }

  /// "ALL SETS DONE" before any set of the exercise is in, then "LOG THE 3 LEFT" / "LOG THE LAST ONE".
  private var batchTitle: String {
    if !model.anyLogged { return copy("All sets done") }
    return model.setsLeft == 1 ? copy("Log the last one") : copy("Log the %@ left", String(model.setsLeft))
  }

  // MARK: 8 · .plates (mock-up b21: the way on once the exercise is done lives in the pinned slot, `bottom`)

  @ViewBuilder private var slot: some View {
    if let caption = model.platesCaption, !model.exerciseDone {
      BBPlates(caption: Text(verbatim: caption)) {
        ForEach(model.plates) { plate in BBPlate(Text(verbatim: plate.label), color: plate.color, ink: plate.ink) }
      }
      .accessibilityElement(children: .combine)
    }
  }

  private func nextTitle(_ next: LoggerModel.Next) -> String {
    switch next {
    case .exercise(_, let name): return copy("Next up: %@", name)
    case .cardio(let minutes): return copy("Cardio finisher · %@ min", String(minutes))
    }
  }
  private func nextIdentifier(_ next: LoggerModel.Next) -> String {
    if case .cardio = next { return "logger.cardio" }
    return "logger.nextExercise"
  }

  // MARK: 9 · .restbar, or the next-exercise preview while you are between sets

  @ViewBuilder private var bottom: some View {
    if model.paused {
      // TASK-027: paused — the bar is dashed grey; a tap (or the header key) resumes.
      Button(action: actions.resume) {
        BBRestBar(look: .paused, showsKeys: false) {
          BBRestKey.adjust(Text(verbatim: "−15s"))
        } clock: {
          BBRestKey.clock(look: .paused, tag: Text(verbatim: copy("Paused")), time: Text(verbatim: copy("Tap to resume")))
        } more: {
          BBRestKey.adjust(Text(verbatim: "+15s"))
        }
      }
      .buttonStyle(BBPressStyle()).bbKeySound(.smallFelt).padding(.horizontal, 12)
      .accessibilityLabel(Text(verbatim: copy("Paused") + ". " + copy("Tap to resume")))
      .accessibilityIdentifier("logger.paused")
    } else if model.finished, let next = model.next {
      // Mock-up b21: the exercise is done and another one waits. While the rest runs this is the rest clock with a
      // line naming the next exercise, and a tap on either moves on (the rest ends, the next exercise is selected);
      // once the rest is over the slot is the NEXT UP key. The last exercise's end (nothing next) is below, as before.
      LoggerTick { now in
        if let end = model.restEnd, now < end {
          VStack(spacing: 4) {
            Button { actions.moveOn(next) } label: {
              BBNextUp(label: Text(verbatim: copy("Next up")), name: Text(verbatim: nextName(next)))
                .frame(maxWidth: .infinity, minHeight: 22).contentShape(Rectangle())
            }
            .buttonStyle(BBPressStyle()).bbKeySound(.small)
            .accessibilityLabel(Text(verbatim: nextTitle(next)))
            .accessibilityIdentifier(nextIdentifier(next))
            LoggerClockBar(
              model: model, end: end, now: now, actions: moving(on: next), copy: { copy($0) },
              startLabel: nextTitle(next))
          }
          .accessibilityElement(children: .contain).accessibilityIdentifier("logger.rest")
        } else {
          Button { actions.moveOn(next) } label: {
            HStack(spacing: 10) {
              Text(verbatim: nextTitle(next)).lineLimit(1).minimumScaleFactor(0.7)
              BBIcon(.arrow, size: 20, stroke: 3)
            }
            .padding(.horizontal, 12)
          }
          .buttonStyle(BBButtonStyle(ghost: .init(height: 60, fontSize: 18, expands: true, lit: true)))
          .accessibilityIdentifier(nextIdentifier(next))
        }
      }
      .padding(.horizontal, 12)
    } else if let end = model.restEnd {
      LoggerTick { now in
        withPairLine(resting: now < end) { LoggerClockBar(model: model, end: end, now: now, actions: actions, copy: { copy($0) }) }
      }
      .padding(.horizontal, 12)
      .accessibilityElement(children: .contain).accessibilityIdentifier("logger.rest")
    } else if let from = model.firstSetFrom, model.setSeconds != nil {
      // TASK-030: before the first logged set, the first set's clock (white, forgiving) has the place.
      LoggerTick { now in
        withPairLine { LoggerClockBar(model: model, end: from, now: now, actions: actions, copy: { copy($0) }, first: true) }
      }
      .padding(.horizontal, 12)
      .accessibilityElement(children: .contain).accessibilityIdentifier("logger.firstSet")
    } else if let from = model.setFrom, model.setSeconds != nil {
      // After GO (this phone's key or the wrist's GO NOW): the set's window runs from the tap, white, yellow, red.
      LoggerTick { now in
        withPairLine { LoggerClockBar(model: model, end: from, now: now, actions: actions, copy: { copy($0) }) }
      }
      .padding(.horizontal, 12)
      .accessibilityElement(children: .contain).accessibilityIdentifier("logger.set")
    } else if !model.exerciseDone, let next = model.next {
      // Between sets there is no clock: the rest bar's slot previews what comes after this exercise,
      // in the dashed "deck row" box of the same page (border 2 dashed #3D5200, fill #12160A).
      Button {
        // b34 (P3): inside a superset the box names the partner that follows ("No rest, then  A2 …").
        if let partner = model.pairLine?.partner { actions.goTo(partner) } else { actions.next(next) }
      } label: {
        BBNextUp(label: Text(verbatim: model.pairLine?.label ?? copy("Next up")),
                 name: Text(verbatim: model.pairLine?.name ?? nextName(next)))
          .padding(.horizontal, 12)
          .frame(maxWidth: .infinity, minHeight: 68)
          .bbBox(18, fill: Color(bbRGB: 0x12160A), border: Color(bbRGB: 0x3D5200), width: 2, dash: [6, 4])
      }
      .buttonStyle(BBPressStyle()).padding(.horizontal, 12)
      .accessibilityIdentifier(nextIdentifier(next))
    }
  }
  /// b34: the superset line ("No rest, then  A2 …", "Round 4  A2 alone · …") over the clock, 4 pt above it.
  @ViewBuilder private func withPairLine<Clock: View>(resting: Bool = false, @ViewBuilder _ clock: () -> Clock) -> some View {
    if let line = model.pairLine, !resting || line.duringRest {
      VStack(spacing: 4) {
        Button {
          if let partner = line.partner { actions.goTo(partner) } else { actions.startNext() }
        } label: {
          BBNextUp(label: Text(verbatim: line.label), name: Text(verbatim: line.name))
            .frame(maxWidth: .infinity, minHeight: 22).contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.small)
        .accessibilityLabel(Text(verbatim: line.label + " " + line.name))
        .accessibilityIdentifier("logger.superset.next")
        clock()
      }
    } else {
      clock()
    }
  }

  /// The clock at an exercise's end: its tap moves on to what is next.
  private func moving(on next: LoggerModel.Next) -> LoggerActions {
    var moving = actions
    moving.startNext = { actions.moveOn(next) }
    return moving
  }
  private func nextName(_ next: LoggerModel.Next) -> String {
    switch next {
    case .exercise(_, let name): return name.prefix(1).uppercased() + name.dropFirst()
    case .cardio(let minutes): return copy("Cardio finisher · %@ min", String(minutes))
    }
  }
}

/// TASK-025 (the feel pass): a logged set answers. `.tick` — the check pops (scale 1 → 1.4 → 0.92 → 1 with a twist);
/// `.row` — the row flashes lime and settles. Only on the change to logged (not on first show, not on undo).
/// Reduce Motion: no pop; the row's flash stays as a short fade.
struct LoggedPop: ViewModifier {
  enum Kind { case tick, row }
  let logged: Bool
  let kind: Kind
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var pops = 0

  func body(content: Content) -> some View {
    Group {
      switch kind {
      case .tick:
        content.keyframeAnimator(initialValue: PopPose(), trigger: pops) { view, pose in
          view.scaleEffect(pose.scale).rotationEffect(.degrees(pose.angle))
        } keyframes: { _ in
          KeyframeTrack(\.scale) {
            SpringKeyframe(reduceMotion ? 1 : 1.4, duration: 0.09, spring: .snappy)
            SpringKeyframe(reduceMotion ? 1 : 0.92, duration: 0.08)
            SpringKeyframe(1, duration: 0.12)
          }
          KeyframeTrack(\.angle) {
            LinearKeyframe(reduceMotion ? 0 : -10, duration: 0.09)
            SpringKeyframe(0, duration: 0.2)
          }
        }
      case .row:
        content.background {
          RoundedRectangle(cornerRadius: 8).fill(BBColor.lime)
            .keyframeAnimator(initialValue: 0.0, trigger: pops) { view, alpha in view.opacity(alpha) } keyframes: { _ in
              LinearKeyframe(0.32, duration: 0.05)
              LinearKeyframe(0, duration: 0.42)
            }
            .padding(.horizontal, -4)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
    }
    .onChange(of: logged) { was, now in if now && !was { pops += 1 } }
  }
}

private struct PackStrip {
  var cards: Int
  var progress: Double
  var secured: Bool
  var pips: [LoggerModel.Pip]
}

private struct CoachStageKey: PreferenceKey {
  static let defaultValue = false
  static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct PopPose {
  var scale: Double = 1
  var angle: Double = 0
}

/// TASK-027: the workout clock under the logger (`b11_clock_states.html`, column B). Lime counts the rest down with
/// the fuse; at zero the bell rings (`RestSession`) and the bar flashes solid lime once, then paper white counts down
/// the time this set should take; then yellow "RUNNING LATE" and red "LATE" count "+m:ss" up from the set's end
/// (never red on CHILL). A tap means "start the next set" in every look; −15 / +15 only while resting.
/// TASK-030: `first` — the workout's first set, `end` is its window's start: white from the start, past zero still
/// white with "+m:ss" counting up; no flash, no lean, no shake.
struct LoggerClockBar: View {
  let model: LoggerModel
  let end: Date
  let now: Date
  let actions: LoggerActions
  let copy: (String) -> String
  var first = false
  /// VoiceOver's name for the clock's tap ("Start next set" unless the tap moves on to the next exercise).
  var startLabel: String? = nil
  @Environment(\.loggerClock) private var clock
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var flashes = 0

  private var window: TimeInterval { Double(model.setSeconds ?? 0) }
  private var phase: WorkoutClockPhase {
    WorkoutClockPhase.at(now, restEnd: end, window: window, gentle: model.chillOvertime, forgiving: first)
  }

  var body: some View {
    let phase = phase
    let look = model.showsFlash ? .flash : Self.look(phase)
    face(look, phase: phase)
      .overlay {
        // The zero flash: one solid lime bar with ink digits, about 0.3 s, over the bar that is already white.
        if clock == .live {
          face(.flash, phase: phase).allowsHitTesting(false).accessibilityHidden(true)
            .keyframeAnimator(initialValue: 0.0, trigger: flashes) { view, alpha in view.opacity(alpha) } keyframes: { _ in
              LinearKeyframe(flashes == 0 ? 0 : 1, duration: 0.01)
              LinearKeyframe(flashes == 0 ? 0 : 1, duration: 0.29)
              LinearKeyframe(0, duration: reduceMotion ? 0.2 : 0.12)
            }
        }
      }
      .onChange(of: phase) { old, new in
        if clock == .live, old == .rest, new == .set, abs(now.timeIntervalSince(end)) < 3 { flashes += 1 }
      }
  }

  static func look(_ phase: WorkoutClockPhase) -> BBClockLook {
    switch phase {
    case .rest: .rest
    case .set: .set
    case .runningLate: .runningLate
    case .late: .late
    }
  }

  private func face(_ look: BBClockLook, phase: WorkoutClockPhase) -> some View {
    let resting = phase == .rest
    let setEnd = end.addingTimeInterval(window)
    let remaining = (resting ? end : setEnd).timeIntervalSince(now)
    let late = phase.isLate ? now.timeIntervalSince(setEnd) : 0
    // TASK-030: the first set's white clock past zero counts up with "+", in the white look.
    let over = first && remaining <= 0
    let seconds = phase.isLate ? late : over ? -remaining : remaining.rounded(.up)
    let time = (phase.isLate || over ? "+" : "") + WorkoutCopy.clock(seconds)
    let restLength = max(1, end.timeIntervalSince(model.restStart.map { min($0, end) } ?? end.addingTimeInterval(-90)))
    let strip: BBClockStrip? =
      resting ? BBClockStrip(left: remaining / restLength, spark: true)
      : phase == .set && window > 0 ? BBClockStrip(left: remaining / window, spark: false) : nil
    let tag: String =
      switch phase {
      case .rest: model.restTag ?? copy("Rest")
      case .set: model.setTag
      case .runningLate: copy("Running late")
      case .late: copy("Late")
      }
    let pop = resting && remaining <= 3 ? 2 : resting && remaining <= 10 ? 1 : 0
    // Red only: a short shake every 10 s until the 4-minute mark; then the bar simply stays as it is.
    let shake = phase == .late ? min(Int(late / 10), 24) : 0
    return BBRestBar(look: look, strip: look == .flash ? nil : strip, showsKeys: resting && look == .rest) {
      Button(action: actions.lessRest) { BBRestKey.adjust(Text(verbatim: "−15s")) }
        .buttonStyle(BBPressStyle()).bbKeySound(.smallFelt).accessibilityIdentifier("logger.rest.less")
    } clock: {
      Button(action: actions.startNext) {
        BBRestKey.clock(
          look: look, tag: Text(verbatim: look == .flash ? model.setTag : tag), time: Text(verbatim: time),
          tick: Int(seconds), pop: look == .rest ? pop : 0, shake: shake)
          // Leave about 3 pt of air between the digits and the strip.
          .padding(.bottom, strip != nil && look != .flash ? 13 : 0)
      }
      // DECISION: the clock that starts the next set is a mid-set key like the steppers: small and felt.
      .buttonStyle(BBPressStyle()).bbKeySound(.smallFelt)
      .accessibilityLabel(Text(verbatim: startLabel ?? copy("Start next set")))
      .accessibilityValue(Text(verbatim: tag + ", " + time))
      .accessibilityIdentifier(first ? "logger.firstSet.next" : "logger.rest.next")
    } more: {
      Button(action: actions.moreRest) { BBRestKey.adjust(Text(verbatim: "+15s")) }
        .buttonStyle(BBPressStyle()).bbKeySound(.smallFelt).accessibilityIdentifier("logger.rest.more")
    }
  }
}

/// Mock-up b24 (A2), replacing b21's banner (founder, 2026-11-29: a banner on the picture cuts the art, and with the
/// set plate the picture carried two): a bare arrow on each side edge of the picture, half-way up, paper with an ink
/// outline and nothing behind it. They step to the previous / next exercise; at either end that side has no arrow.
/// The place ("2/6") is the badge on the top bar's list key (`LoggerStepBadge`).
struct LoggerExerciseSteps: View {
  let steps: ExerciseOrder.Steps
  let goTo: (UUID) -> Void
  let copy: (String) -> String

  var body: some View {
    HStack(spacing: 0) {
      arrow(back: true, to: steps.previous)
      Spacer(minLength: 0)
      arrow(back: false, to: steps.next)
    }
    .accessibilityElement(children: .contain)
  }

  @ViewBuilder private func arrow(back: Bool, to target: UUID?) -> some View {
    if let target {
      Button { goTo(target) } label: {
        ZStack {
          Chevron(back: back).stroke(BBColor.ink, style: StrokeStyle(lineWidth: 6.4, lineCap: .round, lineJoin: .round))
          Chevron(back: back).stroke(BBColor.paper, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 11, height: 22)
        // 44 × 64 pt to tap, the arrow 7 pt in from the picture's edge.
        .padding(back ? .leading : .trailing, 7)
        .frame(width: 44, height: 64, alignment: back ? .leading : .trailing)
        .contentShape(Rectangle())
      }
      .buttonStyle(BBPressStyle()).bbKeySound(.small)
      .accessibilityLabel(Text(verbatim: copy(back ? "Previous exercise" : "Next exercise")))
      .accessibilityIdentifier(back ? "logger.steps.previous" : "logger.steps.next")
    } else {
      Color.clear.frame(width: 44, height: 64).accessibilityHidden(true)
    }
  }

  private struct Chevron: Shape {
    let back: Bool
    func path(in r: CGRect) -> Path {
      var p = Path()
      p.move(to: CGPoint(x: back ? r.maxX : r.minX, y: r.minY))
      p.addLine(to: CGPoint(x: back ? r.minX : r.maxX, y: r.midY))
      p.addLine(to: CGPoint(x: back ? r.maxX : r.minX, y: r.maxY))
      return p
    }
  }
}

/// b24: "2/6" on the corner of the top bar's exercise-list key: ink Anton on a lime capsule with an ink ring.
struct LoggerStepBadge: View {
  let steps: ExerciseOrder.Steps
  var body: some View {
    Text(verbatim: "\(steps.index)/\(steps.count)")
      .font(BBFont.face(.anton, 11.5, relativeTo: .caption2)).tracking(11.5 * 0.04).monospacedDigit()
      .foregroundStyle(BBColor.ink).lineLimit(1).fixedSize()
      .padding(.horizontal, 5).frame(minWidth: 27, minHeight: 16)
      .background(Capsule().fill(BBColor.lime))
      .background(Capsule().fill(BBColor.ink).padding(-2))
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}
