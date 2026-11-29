// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The order of a live workout's exercises (device test 2026-11-29, mock-up b21): stepping to the previous / next
/// exercise, the exercise that comes after this one (the NEXT UP key) and the reorder rule. Pure, so every reader agrees: the logger, its exercise list, the lock-screen card and
/// the watch all read the session's entries in `TrainingStore.ordered(_:)` order, which
/// `TrainingStore.reorderExercises(_:)` rewrites with `reordered`.
enum ExerciseOrder {
  /// Where `current` sits (1-based) among `ids`, how many there are, and the neighbours the logger's arrows go to
  /// (nil at the ends: the arrows do not wrap).
  struct Steps: Equatable {
    var index = 1
    var count = 1
    var previous: UUID? = nil
    var next: UUID? = nil
  }

  static func steps(_ ids: [UUID], current: UUID?) -> Steps {
    guard let current, let i = ids.firstIndex(of: current) else { return Steps(index: 1, count: max(1, ids.count)) }
    return Steps(
      index: i + 1, count: ids.count, previous: i > 0 ? ids[i - 1] : nil, next: i + 1 < ids.count ? ids[i + 1] : nil)
  }

  /// The reorder rule: finished exercises (every set logged or missed) keep their places; the unfinished ones take
  /// the remaining places in the order they have in `proposed`. Ids in `proposed` that are finished or unknown are
  /// ignored; unfinished ids missing from it follow in their current order.
  static func reordered(_ current: [UUID], finished: Set<UUID>, proposed: [UUID]) -> [UUID] {
    let open = current.filter { !finished.contains($0) }
    var seen = Set<UUID>()
    var moving = proposed.filter { open.contains($0) && seen.insert($0).inserted }
    moving += open.filter { !seen.contains($0) }
    var next = moving.makeIterator()
    return current.map { finished.contains($0) ? $0 : next.next() ?? $0 }
  }

  /// The list's drag: `id` moved to the `slot`-th unfinished place (0-based, clamped), the rule above applied.
  static func move(_ current: [UUID], finished: Set<UUID>, id: UUID, toSlot slot: Int) -> [UUID] {
    var open = current.filter { !finished.contains($0) }
    guard let from = open.firstIndex(of: id) else { return current }
    open.remove(at: from)
    open.insert(id, at: min(max(0, slot), open.count))
    return reordered(current, finished: finished, proposed: open)
  }

  /// The exercise after `current` that still has an open set, walking the order and wrapping round (as the
  /// lock screen walks, `TrainingStore.nextSet`); never `current` itself. Nil when no other exercise has one.
  static func following(_ entries: [TrainingEntryView], after current: UUID) -> TrainingEntryView? {
    let open = { (e: TrainingEntryView) in e.rows.contains { $0.completedAt == nil && !$0.isFailed } }
    guard let i = entries.firstIndex(where: { $0.id == current }) else { return entries.first(where: open) }
    for k in 1..<max(1, entries.count) {
      let entry = entries[(i + k) % entries.count]
      if open(entry) { return entry }
    }
    return nil
  }

  /// Every set of the exercise is logged or missed.
  static func finished(_ entry: TrainingEntryView) -> Bool {
    !entry.rows.isEmpty && entry.rows.allSatisfy { $0.completedAt != nil || $0.isFailed }
  }
}
