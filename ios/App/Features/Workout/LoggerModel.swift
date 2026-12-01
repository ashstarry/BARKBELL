// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import DesignSystem
import OpenGymCore
import SwiftUI

/// Everything the logger screen draws, already formatted. Built from the live session by `WorkoutLoggerView`
/// and from fixed data by the debug screen fixtures, so both go through the same surface.
struct LoggerModel {
  enum RowState { case logged, missed, current, pending }
  struct Row: Identifiable {
    let id: UUID
    let index: Int
    let badge: String
    let warm: Bool
    let last: String
    let pr: Bool
    let weight: String
    let reps: String
    let state: RowState
    /// The most recently logged set of the workout: tapping its check takes it back (`TrainingStore.undoLastSet()`).
    var undoable = false
    /// b34: the drops hung under this set (nil: none).
    var strip: DropStrip? = nil
  }
  /// b34: a set's drop strip, formatted (`LoggerPairs.Strip`).
  struct DropStrip: Equatable {
    struct Chip: Equatable {
      let text: String
      let state: LoggerPairs.Strip.Chip
      /// VoiceOver: "Drop 1: 80 × 6".
      let label: String
    }
    let planned: Bool
    let chips: [Chip]
    let tail: LoggerPairs.Strip.Tail
    /// "2 drops · no rest" (planned only).
    let label: String
    let undoable: Bool
    let running: Bool
  }
  /// b34: the superset line over the clock ("No rest, then" + "A2 Barbell hip thrust").
  struct PairLine: Equatable {
    let label: String
    let name: String
    /// The partner the line names (a tap goes there); nil for "A2 alone" (a tap starts the set).
    let partner: UUID?
    /// "A2 alone" stays during the rest; the partner line shows only while the set itself is on.
    var duringRest: Bool { partner == nil }
  }
  struct Pip: Identifiable {
    let id: Int
    let art: String?
    let live: Bool
  }
  struct Plate: Identifiable {
    let id: Int
    let label: String
    let color: Color
    let ink: Color
  }
  enum Next {
    case exercise(UUID, String)
    case cardio(Int)
  }

  var startedAt: Date
  var summary: String
  var finishLit: Bool
  var packProgress: Double
  /// Cards in today's workout pack (0–3): one lights at 20, 60 and 80 % of the plan.
  var packCards: Int
  /// From the first card the pack is the user's even if they stop.
  var packSecured: Bool
  var pips: [Pip]
  var exerciseID: String
  var name: String
  var muscles: String
  var cueLines: [String]
  var tallyDone: Int
  var tallyTotal: Int
  var unitHeader: String
  var timed: Bool
  var rows: [Row]
  var note: String
  var platesCaption: String?
  var plates: [Plate]
  var next: Next?
  var restEnd: Date?
  /// CHILL tier: the clock never turns red; it stays yellow (TASK-027).
  var chillOvertime = false
  var sound: String?
  var shakes: Int
  /// TASK-027: when the running rest began (the fuse's full length), the seconds the next set should take and its
  /// tag ("SET 3 OF 4").
  var restStart: Date? = nil
  var setSeconds: Int? = nil
  var setTag: String = ""
  /// TASK-030: nothing of the workout is logged yet: when the first set's window began (the clock is white from here,
  /// then "+m:ss", never yellow or red). Nil once a set is logged.
  var firstSetFrom: Date? = nil
  /// After GO (on the phone or the wrist) with no rest running: when this set's window began; the clock is white from
  /// here, then yellow and red, as after a rest that ran out. Nil otherwise.
  var setFrom: Date? = nil
  /// TASK-027: the pause (when it began, nil when not paused) and the workout's earlier paused seconds.
  var pausedAt: Date? = nil
  var pausedSeconds: TimeInterval = 0
  /// TASK-027: planned sets of this exercise still open ("LOG THE 3 LEFT"), and whether any of its working sets is in.
  var setsLeft: Int = 0
  var anyLogged: Bool = false
  /// Screen fixtures: draw the clock in its one-off zero flash.
  var showsFlash = false
  /// Mock-up b21: "EXERCISE 2 / 4" on the picture, and the exercises its arrows (and a swipe) go to.
  var steps = ExerciseOrder.Steps()
  /// b34: the superset tag on the picture ("A1"; nil outside a superset) and its yellow "!" (a risky pair).
  var pairTag: String? = nil
  var pairRisky = false
  /// b34: "No rest, then  A2 …" / "Round 4  A2 alone · …" over the clock or in the ready box.
  var pairLine: PairLine? = nil
  /// b34: the rest clock's tag when it is not the plain "REST" ("ROUND 2 DONE · REST", "HEAVY PAIR · RESET").
  var restTag: String? = nil
  /// b34: the quiet "Add a drop? · 80" chip (the row it hangs on, its words), nil otherwise.
  var dropOffer: (rowID: UUID, label: String, short: String)? = nil
  /// b34: a drop chain of this exercise runs (no rest; the set clock times the drop).
  var dropRunning = false

  var paused: Bool { pausedAt != nil }
  /// b34: every set is in and no drop of it runs (the DONE stamp, the way on to the next exercise).
  var finished: Bool { exerciseDone && !dropRunning }
  /// The workout's running time at `now`, paused time left out.
  func activeSeconds(_ now: Date) -> TimeInterval {
    max(0, now.timeIntervalSince(startedAt) - pausedSeconds - (pausedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0))
  }

  var exerciseDone: Bool { !rows.isEmpty && rows.allSatisfy { $0.state == .logged || $0.state == .missed } }
  var currentRow: Row? { rows.first { $0.state == .current } }

  /// Where the three cards of today's pack light up (docs/06 §5.3).
  static let milestones: [Double] = [0.2, 0.6, 0.8]
}

extension LoggerModel {
  /// Formats one session for the surface. `plates` is the stack for the next set; `liveCards` are the deck
  /// cards whose effects have fired so far.
  @MainActor static func make(
    session: TrainingSessionView, entry: TrainingEntryView, catalogue: (String) -> CatalogueExercise?,
    unit: MassUnit, plates: PlateCalculator.Row?, deckIDs: [String], liveCards: Set<String>,
    sound: String?, shakes: Int, locale: Locale, pairGap: Int = 0
  ) -> LoggerModel {
    func weight(_ kg: Double) -> String { WorkoutCopy.number(Mass.kilograms(kg).value(in: unit), locale) }
    // b29: a body-weight move's cell says BW, BW+10 or BW−20 (it used to say "0").
    func load(_ kg: Double, assist: Bool) -> String {
      entry.bodyweight ? BodyweightLift.label(kg: kg, assist: assist, unit: unit, word: WorkoutCopy.text("logger.bw", locale)) : weight(kg)
    }
    let lang: ExerciseLanguage = locale.language.languageCode?.identifier == "es" ? .spanish : .english
    let move = catalogue(entry.exerciseID)
    let logged = session.entries.flatMap(\.rows).filter { $0.completedAt != nil && !$0.isFailed }
    // b34: logged drops count toward the weight moved.
    let moved = logged.reduce(0) { $0 + $1.kg * Double($1.reps) + $1.drops.filter(\.done).reduce(0) { $0 + $1.kg * Double($1.reps) } }
    let summary = WorkoutCopy.text(
      logged.count == 1 ? "%@ set done · %@ %@ moved" : "%@ sets done · %@ %@ moved", locale,
      String(logged.count), weight(moved), unit.rawValue)
    let first = entry.rows.first { $0.completedAt == nil && !$0.isFailed }?.id
    let rows = entry.rows.enumerated().map { ix, row -> Row in
      let state: RowState =
        row.isFailed ? .missed : row.completedAt != nil ? .logged : row.id == first ? .current : .pending
      let last =
        entry.timed
        ? row.previousReps.map { String($0) + " s" } ?? "—"
        : row.previousKg.flatMap { kg in row.previousReps.map { load(kg, assist: row.previousAssist) + "×" + String($0) } } ?? "—"
      return Row(
        id: row.id, index: ix,
        badge: row.isWarmup
          ? WorkoutCopy.text("Warm", locale) : String(entry.rows[...ix].filter { !$0.isWarmup }.count),
        warm: row.isWarmup, last: last, pr: row.isPR && state == .logged,
        weight: entry.timed ? String(entry.targetReps) + " s" : load(row.kg, assist: row.assist), reps: String(row.reps),
        state: state, undoable: state != .current && state != .pending && LoggerPairs.rowUndoable(row, session),
        strip: LoggerPairs.strip(row, session).map { dropStrip($0, unit: unit, locale: locale) })
    }
    let done = entry.rows.filter { $0.completedAt != nil || $0.isFailed }.count
    // Mock-up b21: the next exercise is the one after this in the workout's order (wrapping round), as the lock screen
    // and the watch walk it; it used to be the first open one from the top.
    let following = ExerciseOrder.following(session.entries, after: entry.id)
    let next: Next? =
      following.map { .exercise($0.id, WorkoutCopy.exercise(catalogue($0.exerciseID), locale)) }
      ?? (session.cardioMinutes > 0 && !session.cardioDone ? .cardio(session.cardioMinutes) : nil)
    let target = move?.text(lang)
    let muscles = [target?.target, target?.secondaryMuscles.first].compactMap { $0 }.filter { !$0.isEmpty }
    let ids = Array(deckIDs.prefix(3))
    let pips = (0..<3).map { i -> Pip in
      let id = ids.indices.contains(i) ? ids[i] : nil
      return Pip(
        id: i, art: id.flatMap { Int($0) }.flatMap(CardArtwork.name(for:)),
        live: id.map(liveCards.contains) ?? false)
    }
    let nextKg = entry.rows.first { $0.id == first }?.kg ?? entry.targetKg
    var model = LoggerModel(
      startedAt: session.startedAt, summary: summary,
      finishLit: (session.score?.workout.completionFraction ?? 0) >= 1,
      packProgress: session.progress, packCards: min(3, max(0, session.cardsGained)), packSecured: session.lockedPacks,
      pips: pips, exerciseID: entry.exerciseID, name: WorkoutCopy.exercise(move, locale),
      muscles: muscles.joined(separator: " · "),
      cueLines: cueLines(
        WorkoutCopy.text(cue(move, count: entry.rows.filter { !$0.isWarmup && $0.completedAt != nil }.count), locale)),
      tallyDone: done, tallyTotal: entry.rows.count,
      unitHeader: entry.timed ? WorkoutCopy.text("Target", locale) : unit.rawValue.uppercased(),
      timed: entry.timed, rows: rows, note: entry.note,
      // b29: no plate strip on a body-weight move.
      platesCaption: entry.timed || entry.bodyweight ? nil : plates.map { platesCaption($0, kg: nextKg, unit: unit, locale: locale) },
      plates: entry.timed || entry.bodyweight ? [] : plates.map { plateChips($0, unit: unit, locale: locale) } ?? [],
      next: next, restEnd: session.restDeadline, sound: sound, shakes: shakes,
      restStart: session.lastLoggedAt, setSeconds: session.nextSet?.seconds,
      setTag: session.nextSet.map {
        WorkoutCopy.text($0.warmup ? "Warm-up %@ of %@" : "Set %@ of %@", locale, String($0.index), String($0.total))
      } ?? "",
      firstSetFrom: session.firstSetFrom,
      setFrom: session.setFrom,
      pausedAt: session.pausedAt, pausedSeconds: session.pausedSeconds,
      setsLeft: entry.rows.filter { !$0.isWarmup && !$0.isAdded && $0.completedAt == nil && !$0.isFailed }.count,
      anyLogged: entry.rows.contains { !$0.isWarmup && $0.completedAt != nil },
      steps: ExerciseOrder.steps(session.entries.map(\.id), current: entry.id))
    model.pair(session: session, entry: entry, catalogue: catalogue, unit: unit, locale: locale, gap: pairGap)
    return model
  }

  /// b34: the superset tag, line and clock tags, and the drop offer of `entry`.
  @MainActor mutating func pair(
    session: TrainingSessionView, entry: TrainingEntryView, catalogue: (String) -> CatalogueExercise?, unit: MassUnit,
    locale: Locale, gap: Int
  ) {
    func text(_ key: String, _ args: CVarArg...) -> String {
      String(format: WorkoutCopy.text(key, locale), locale: locale, arguments: args)
    }
    func name(_ id: UUID) -> String {
      WorkoutCopy.exercise(catalogue(session.entries.first { $0.id == id }?.exerciseID ?? ""), locale)
    }
    pairTag = entry.superset?.tag
    pairRisky = entry.superset?.risky ?? false
    switch LoggerPairs.line(session, entry, gap: gap) {
    case .partner(let id, let tag, let gap)?:
      let full = name(id)
      pairLine = PairLine(
        label: gap > 0 ? text("logger.superset.resetThen", WorkoutCopy.clock(Double(gap))) : text("logger.superset.noRestThen"),
        name: tag + " " + full.prefix(1).uppercased() + full.dropFirst(), partner: id)
    case .alone(let round, let tag, let done)?:
      pairLine = PairLine(
        label: text("logger.superset.round", String(round)), name: text("logger.superset.alone", tag, name(done)), partner: nil)
    case nil:
      pairLine = nil
    }
    switch LoggerPairs.setTag(session, entry) {
    case .drop(let n, let of)?:
      setTag = of > 0 ? text("logger.clock.dropOf", String(n), String(of)) : text("logger.clock.drop", String(n))
    case .member(let tag, let set, let of)?: setTag = text("logger.clock.memberSet", tag, String(set), String(of))
    case .noRest(let tag)?: setTag = text("logger.clock.noRest", tag)
    case nil: break
    }
    switch LoggerPairs.restTag(session, entry) {
    case .round(let n)?: restTag = text("logger.clock.roundRest", String(n))
    case .reset?: restTag = text("logger.clock.reset")
    case nil: restTag = nil
    }
    dropRunning = session.dropRow.map { id in entry.rows.contains { $0.id == id } } ?? false
    if let offer = session.dropOffer, entry.rows.contains(where: { $0.id == offer.rowID }) {
      let weight = WorkoutCopy.number(Mass.kilograms(offer.kg).value(in: unit), locale)
      dropOffer = (offer.rowID, text("logger.drop.offer", weight), text("logger.drop.offer.short", weight))
    }
  }

  /// b34: a set's drop strip in the workout's unit.
  static func dropStrip(_ strip: LoggerPairs.Strip, unit: MassUnit, locale: Locale) -> DropStrip {
    func w(_ kg: Double) -> String { WorkoutCopy.number(Mass.kilograms(kg).value(in: unit), locale) }
    let chips = strip.chips.enumerated().map { i, chip -> DropStrip.Chip in
      let (text, kg, reps): (String, Double, Int?) =
        switch chip {
        case .done(let kg, let reps), .active(let kg, let reps): (w(kg) + " × " + String(reps), kg, reps)
        case .waiting(let kg): (w(kg), kg, nil)
        }
      let label = WorkoutCopy.text("logger.drop.a11y", locale, String(i + 1), w(kg), reps.map(String.init) ?? "—")
      return DropStrip.Chip(text: text, state: chip, label: label)
    }
    let count = strip.chips.count
    let label = count == 1 ? WorkoutCopy.text("logger.drop.planned.one", locale)
      : WorkoutCopy.text("logger.drop.planned.other", locale, String(count))
    return DropStrip(planned: strip.planned, chips: chips, tail: strip.tail, label: label, undoable: strip.undoable,
                     running: strip.running)
  }

  /// The coach's scribble for the set about to start; it changes every set.
  static func cue(_ move: CatalogueExercise?, count: Int) -> String {
    let name = move?.movement.name ?? ""
    let cues: [String]
    if name.contains("squat") || name.contains("leg press") {
      cues = ["Brace first", "Knees out", "Heels down"]
    } else if name.contains("press") || name.contains("push") {
      cues = ["Wrists stacked", "Stay planted", "Control the return"]
    } else {
      cues = ["Brace first", "Keep it smooth", "Control the return"]
    }
    return cues[count % cues.count]
  }

  /// Splits a cue into at most two balanced, upper-cased lines, as the prototype breaks "KNEES / OUT".
  static func cueLines(_ text: String) -> [String] {
    let words = text.uppercased().split(separator: " ").map(String.init)
    guard words.count > 1 else { return words }
    var best = (cost: Int.max, split: 1)
    for split in 1..<words.count {
      let a = words[..<split].joined(separator: " ").count, b = words[split...].joined(separator: " ").count
      if max(a, b) < best.cost { best = (max(a, b), split) }
    }
    return [words[..<best.split].joined(separator: " "), words[best.split...].joined(separator: " ")]
  }

  static func platesCaption(_ row: PlateCalculator.Row, kg: Double, unit: MassUnit, locale: Locale) -> String {
    let total = WorkoutCopy.number(Mass.kilograms(kg).value(in: unit), locale) + " " + unit.rawValue.uppercased()
    // 2026-11-30 (founder): "22.5 KG · EACH SIDE" read as 22.5 kg on each side; the pair case now says what the
    // total is made of ("22.5 KG = BAR + EACH SIDE", then the plates for one side).
    if !row.barOnly && row.kind == .pairs {
      var line = total + " = " + WorkoutCopy.text("Bar + each side", locale)
      let missing = row.stack.missing.value(in: unit)
      if missing > 0 { line += " · " + WorkoutCopy.text("%@ short", locale, WorkoutCopy.number(missing, locale)) }
      return line
    }
    var parts = [total]
    parts.append(WorkoutCopy.text(row.barOnly ? "Bar only" : "On the stack", locale))
    let missing = row.stack.missing.value(in: unit)
    if missing > 0 { parts.append(WorkoutCopy.text("%@ short", locale, WorkoutCopy.number(missing, locale))) }
    return parts.joined(separator: " · ")
  }

  static func plateChips(_ row: PlateCalculator.Row, unit: MassUnit, locale: Locale) -> [Plate] {
    guard !row.barOnly else { return [] }
    return row.stack.plates.enumerated().map { i, mass in
      let value = mass.value(in: unit)
      let (fill, ink) = plateColor(value, unit: unit)
      // Plates keep two decimals: a 1.25 kg plate must not read "1.2" (founder's 15 Pro, 2026-11-30).
      return Plate(id: i, label: TrainingNumber.format(value, decimals: 2), color: fill, ink: ink)
    }
  }

  /// Bumper colours. The prototype fixes 45 lb blue (#2B6CFF) and 35 lb amber (#E0A100); the rest follow the
  /// usual competition order (DECISION: designed, not in the mockup).
  static func plateColor(_ value: Double, unit: MassUnit) -> (Color, Color) {
    let blue = Color(red: 43 / 255, green: 108 / 255, blue: 1), amber = Color(red: 224 / 255, green: 161 / 255, blue: 0)
    let green = Color(red: 31 / 255, green: 157 / 255, blue: 85 / 255), red = Color(red: 229 / 255, green: 50 / 255, blue: 45 / 255)
    let grey = Color(red: 107 / 255, green: 108 / 255, blue: 122 / 255)
    switch (unit, value) {
    case (.lb, 45), (.kg, 20): return (blue, .white)
    case (.lb, 35), (.kg, 15): return (amber, .white)
    case (.lb, 25), (.kg, 10): return (green, .white)
    case (.kg, 25): return (red, .white)
    case (.lb, 10), (.kg, 5): return (BBColor.bright, BBColor.ink)
    default: return (grey, .white)
    }
  }
}
