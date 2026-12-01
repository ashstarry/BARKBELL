// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// b34 (`b34_superset_dropset_v4.html`, phones S1r–S4r, M1–M5, PL2, PL3c, P3): what the logger says about supersets
/// and drop sets, read from the live session view. Pure: the surface formats it (`LoggerModel.make`).
enum LoggerPairs {
  /// The line over the clock (or in the dashed ready box) inside a superset.
  enum Line: Equatable {
    /// "No rest, then  A2 Barbell hip thrust →" (`gap` 0) or "0:30 reset, then  A2 …" — what this set leads to. It
    /// belongs to the set itself: while a rest runs the plate strip has the room (S3r), so it shows outside rests.
    case partner(entryID: UUID, tag: String, gap: Int)
    /// "Round 4  A2 alone · squat is done →": the other members are done, this one goes on alone.
    case alone(round: Int, tag: String, doneEntryID: UUID)
  }

  /// The set clock's tag inside a superset or a drop chain.
  enum SetTag: Equatable {
    /// "DROP 1 OF 2 · NO REST" (`of` 0: a drop added on the spot, "DROP 1 · NO REST").
    case drop(Int, of: Int)
    /// "A1 · SET 2 OF 3".
    case member(String, set: Int, of: Int)
    /// "A2 · NO REST": straight on from the partner's set.
    case noRest(String)
  }

  /// The rest clock's tag inside a superset.
  enum RestTag: Equatable {
    /// "ROUND 2 DONE · REST".
    case round(Int)
    /// "HEAVY PAIR · RESET": the reset between the members of a risky pair.
    case reset
  }

  /// The strip of drops hung under a set row.
  struct Strip: Equatable {
    enum Chip: Equatable {
      case done(kg: Double, reps: Int)
      case active(kg: Double, reps: Int)
      case waiting(kg: Double)
    }
    enum Tail: Equatable {
      /// Planned drops before the set is reached: "2 DROPS · NO REST".
      case planned(Int)
      /// A drop is open: the tick logs it with the suggested numbers.
      case tick
      /// Every drop is logged.
      case ticked
    }
    /// Dashed, before the set is logged.
    var planned: Bool
    var chips: [Chip]
    var tail: Tail
    /// The logged tick takes the latest drop back (`undoLastSet()`).
    var undoable: Bool
    /// The drop chain of this row runs right now.
    var running: Bool
  }

  private static func open(_ row: TrainingSetView) -> Bool { row.completedAt == nil && !row.isFailed }
  private static func openWork(_ e: TrainingEntryView) -> Bool { e.rows.contains { !$0.isWarmup && open($0) } }
  private static func members(_ s: TrainingSessionView, _ badge: SupersetBadge) -> [TrainingEntryView] {
    s.entries.filter { $0.superset?.group == badge.group }
  }

  /// The superset line for `entry`, the exercise on screen. `gap` is the pair's reset (seconds), used before the
  /// members alternate (a warm-up is current: the flow preview is nil then).
  static func line(_ s: TrainingSessionView, _ entry: TrainingEntryView, gap: Int = 0) -> Line? {
    guard let badge = entry.superset, s.dropRow == nil, openWork(entry) else { return nil }
    let others = members(s, badge).filter { $0.id != entry.id }
    guard !others.isEmpty else { return nil }
    if others.allSatisfy({ !openWork($0) }) {
      let finished = entry.rows.filter { !$0.isWarmup && !open($0) }.count
      return .alone(round: finished + 1, tag: badge.tag, doneEntryID: others[0].id)
    }
    if case .partner(let id, let gap) = s.flow, let next = s.entries.first(where: { $0.id == id }), let tag = next.superset?.tag {
      return .partner(entryID: id, tag: tag, gap: gap)
    }
    // Before the members alternate (a warm-up is the open row): the partner that follows the warm-ups.
    guard s.flow == nil, entry.rows.first(where: open)?.isWarmup == true else { return nil }
    let all = members(s, badge)
    guard let at = all.firstIndex(where: { $0.id == entry.id }) else { return nil }
    let order = all[(at + 1)...] + all[..<at]
    guard let next = order.first(where: openWork), let tag = next.superset?.tag else { return nil }
    return .partner(entryID: next.id, tag: tag, gap: gap)
  }

  /// The set clock's tag for `entry` (nil: the ordinary "SET 2 OF 3").
  static func setTag(_ s: TrainingSessionView, _ entry: TrainingEntryView) -> SetTag? {
    guard let next = s.nextSet, next.entryID == entry.id else { return nil }
    if let drop = next.drop { return .drop(drop + 1, of: next.plannedDrops) }
    guard let badge = entry.superset, !next.warmup else { return nil }
    if s.restDeadline == nil, let from = s.setFrom, from == s.lastLoggedAt { return .noRest(badge.tag) }
    return .member(badge.tag, set: next.index, of: next.total)
  }

  /// The rest clock's tag for `entry` (nil: the ordinary "REST").
  static func restTag(_ s: TrainingSessionView, _ entry: TrainingEntryView) -> RestTag? {
    guard s.restDeadline != nil, let badge = entry.superset else { return nil }
    switch s.restKind {
    case "round":
      let done = members(s, badge).map { $0.rows.filter { !$0.isWarmup && !open($0) }.count }.max() ?? 0
      return .round(max(1, done))
    case "gap": return badge.risky ? .reset : nil
    default: return nil
    }
  }

  /// The drop strip under `row` of the exercise on screen, or nil (no drops on it).
  static func strip(_ row: TrainingSetView, _ s: TrainingSessionView) -> Strip? {
    guard !row.isWarmup, !row.drops.isEmpty, !row.isFailed else { return nil }
    if row.completedAt == nil {
      return Strip(planned: true, chips: row.drops.map { .waiting(kg: $0.kg) }, tail: .planned(row.drops.count),
                   undoable: false, running: false)
    }
    let running = s.dropRow == row.id
    let first = row.drops.firstIndex { !$0.done }
    let chips: [Strip.Chip] = row.drops.enumerated().map { i, d in
      d.done ? .done(kg: d.kg, reps: d.reps) : running && i == first ? .active(kg: d.kg, reps: d.reps) : .waiting(kg: d.kg)
    }
    let ticked = first == nil
    return Strip(planned: false, chips: chips, tail: ticked ? .ticked : .tick,
                 undoable: ticked && s.undoableSetID == row.id, running: running)
  }

  /// Whether the set row's own check takes it back: never while a drop of it is logged (the strip's tick does).
  static func rowUndoable(_ row: TrainingSetView, _ s: TrainingSessionView) -> Bool {
    row.id == s.undoableSetID && !row.drops.contains(where: \.done)
  }
}

/// b34: a short coach line of the superset / drop features in the logger's strip row (the `.mutter` balloon), text
/// only. Each kind is said at most once per workout and key (`once`).
struct LoggerStripLine: Equatable {
  let id = UUID()
  let text: String

  @MainActor private static var said: Set<String> = []
  /// True the first time `key` is asked in this run of the app.
  @MainActor static func once(_ key: String) -> Bool { said.insert(key).inserted }
}
