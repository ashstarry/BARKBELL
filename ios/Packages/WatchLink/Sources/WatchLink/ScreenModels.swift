// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Editable numeric tile currently assigned to the Digital Crown.
public enum Tile: String, Codable, Sendable { case amount, weight }
/// A draft belongs to one row. Snapshot refreshes cannot erase edits while the user turns the crown.
public struct SetScreen: Codable, Equatable, Sendable {
  public let moveID: Int, rowID: Int, name: String, ordinal: Int, total: Int, unit: LoadUnit,
    amountUnit: AmountUnit, warmup: Bool
  public let coach: Coach
  public var pose: Pose { .idle }
  public var focus = Tile.amount
  public var weight: Double, amount: Int
  public let previousWeight: Double?, previousAmount: Int?, choices: [Double]
  private var withinKind: Int?, countOfKind: Int?
  public var kindOrdinal: Int { withinKind ?? ordinal }
  public var kindTotal: Int { countOfKind ?? total }
  public var provisional: Bool { rowID < 0 }
  public let showCrownHint: Bool
  /// b34: the move's superset tag ("A2"), nil when done on its own. Warm-ups never carry it (done alone).
  public private(set) var superset: String?
  /// b34: the set arrived straight from its superset partner with no rest ("NO REST" on the set page).
  public private(set) var noRest = false
  /// b34: this page logs a drop of the set (0-based: "DROP 1" is 0) rather than the set itself.
  public private(set) var drop: Int?
  /// b34: what the drop comes after ("AFTER 47.5 × 8"): the set's or the previous drop's load and amount.
  public private(set) var afterWeight: Double?, afterAmount: Int?
  /// The draft's identity: a drop page of a set is a new draft, not the set's.
  public var key: String { "\(rowID)/\(drop.map(String.init) ?? "-")" }
  /// Build the default amount-focused draft for the pending row (or the drop that is next), returning nil if none
  /// exists.
  public init?(state: WorkoutState, teaching: CrownTeaching) {
    if let target = state.dropTarget, let drops = target.row.drops {
      // b34: a drop chain runs: the drop is next, no rest, whatever the current move says.
      let move = target.move
      let open = drops[target.drop]
      moveID = move.id
      rowID = target.row.id
      name = move.name
      let work = move.rows.filter { !$0.warmup }
      ordinal = (move.rows.firstIndex { $0.id == target.row.id } ?? 0) + 1
      total = move.rows.count
      withinKind = (work.firstIndex { $0.id == target.row.id } ?? 0) + 1
      countOfKind = work.count
      weight = open.weight
      amount = open.amount
      warmup = false
      unit = move.unit
      amountUnit = move.amountUnit
      previousWeight = nil
      previousAmount = nil
      choices = move.unit == .bodyweight ? [] : Array(Set(move.loads + [open.weight])).sorted()
      coach = state.coach
      showCrownHint = false
      drop = target.drop
      let before = target.drop > 0 ? drops[target.drop - 1] : nil
      afterWeight = before?.weight ?? target.row.weight
      afterAmount = before?.amount ?? target.row.amount
      return
    }
    guard let move = state.move, let row = state.row,
      let index = move.rows.firstIndex(where: { $0.id == row.id })
    else { return nil }
    if !row.warmup, let tag = move.superset {
      superset = tag.tag
      noRest = state.straightOn == true && state.restEnd == nil
    }
    moveID = move.id
    rowID = row.id
    name = move.name
    ordinal = index + 1
    total = move.rows.count
    withinKind = move.rows[...index].filter { $0.warmup == row.warmup }.count
    countOfKind = move.rows.filter { $0.warmup == row.warmup }.count
    weight = row.weight
    amount = row.amount
    warmup = row.warmup
    unit = move.unit
    amountUnit = move.amountUnit
    previousWeight = move.previousWeight
    previousAmount = move.previousAmount
    choices = move.loads
    coach = state.coach
    showCrownHint = teaching.showCrownHint
  }
  /// Move crown focus; selecting the load tile on a bodyweight row has no effect.
  public mutating func select(_ tile: Tile) {
    if tile != .weight || unit != .bodyweight { focus = tile }
  }
  /// Apply detents to the focused tile if the luminance guard permits it.
  public mutating func turn(_ detents: Int, at now: Date, guard gate: CrownGuard) {
    guard gate.allows(now), (-1000...1000).contains(detents), detents != 0 else { return }
    switch focus {
    case .amount: amount = max(1, min(86_400, amount + detents * (amountUnit == .seconds ? 5 : 1)))
    case .weight:
      guard let index = choices.firstIndex(of: weight) else { return }
      weight = choices[min(choices.count - 1, max(0, index + detents))]
    }
  }
  public var log: Action { drop == nil ? .log(weight: weight, amount: amount) : .logDrop(weight: weight, amount: amount) }
}
/// Exclusive primary-screen route, including cardio before final completion.
public enum MainPage: Equatable, Sendable {
  case set(SetScreen, overtime: Int?, onTime: Bool)
  case rest(deadline: Date, remaining: Int, total: Int, next: SetScreen, pose: Pose, dimmed: Bool)
  case go(deadline: Date, remaining: Int, next: SetScreen)
  case allDone(Coach)
  case cardio(Cardio, bpm: Double?)
  case finished(Summary)
}
/// The phone's three-state set clock (TASK-027) on the wrist's set page: paper white counting down the time the set
/// should take, then yellow "+m:ss" (running late) and, two minutes later, red "+m:ss" (never red on the CHILL tier).
/// The workout's first set is forgiving (TASK-030): white, and past its end still white with "+m:ss".
public struct SetClock: Equatable, Sendable {
  public enum Look: String, Sendable { case window, runningLate, late }
  public let look: Look
  /// Seconds left of the window (`window`, not over), otherwise seconds past the window's end.
  public let seconds: Int
  /// True when `seconds` count up past the window's end ("+m:ss").
  public let over: Bool
  /// Seconds after the window's end at which yellow turns red (the phone's `WorkoutClockPhase.redAfter`).
  public static let redAfter: TimeInterval = 120
  public init(look: Look, seconds: Int, over: Bool) {
    self.look = look
    self.seconds = seconds
    self.over = over
  }

  /// The clock at phone time `now`, or nil when there is none: no window from the phone (an older phone, or a set
  /// logged on the wrist that the phone has not answered yet), a rest still running, a pause, or no set left.
  public static func at(_ now: Date, state: WorkoutState) -> SetClock? {
    guard state.running, state.summary == nil, state.paused != true, state.row != nil,
      let end = state.setEnd
    else { return nil }
    if let rest = state.restEnd, now < rest { return nil }
    let forgiving = state.moves.allSatisfy { $0.rows.allSatisfy { $0.status == .pending } }
    let left = end.timeIntervalSince(now)
    if left > 0 { return SetClock(look: .window, seconds: Int(left.rounded(.up)), over: false) }
    let past = Int(-left)
    if forgiving { return SetClock(look: .window, seconds: past, over: true) }
    let red = state.tier != .chill && -left >= redAfter
    return SetClock(look: red ? .late : .runningLate, seconds: past, over: true)
  }
}
/// Pure conversions from authoritative data and a supplied time to watch page models.
public enum ScreenProjection {
  /// Select the main route using phone time, including the finisher and no-final-rest cases.
  public static func main(_ state: WorkoutState, now: Date, dimmed: Bool, teaching: CrownTeaching)
    -> MainPage
  {
    if let summary = state.summary { return .finished(summary) }
    guard let next = SetScreen(state: state, teaching: teaching) else {
      if var cardio = state.cardio {
        // The phone sends no snapshot per second: the wrist's clock runs on by itself.
        cardio.elapsed = cardio.elapsed(at: now)
        return .cardio(cardio, bpm: state.heartRate)
      }
      return .allDone(state.coach)
    }
    if let end = state.restEnd {
      switch RestPhase.at(now, deadline: end) {
      case .rest(let seconds, let pose):
        return .rest(
          deadline: end, remaining: seconds, total: state.restLength, next: next, pose: pose,
          dimmed: dimmed)
      case .go(let left): return .go(deadline: end, remaining: left, next: next)
      case .set(let overtime): return .set(next, overtime: overtime, onTime: false)
      }
    }
    return .set(next, overtime: nil, onTime: state.row?.onTime ?? false)
  }
  /// Resolve the exercise to extend: just logged during rest, otherwise currently displayed.
  public static func addTarget(_ state: WorkoutState, now: Date) -> Int? {
    if let deadline = state.restEnd, now < deadline, let row = state.lastLoggedRow {
      return state.moves.first { $0.rows.contains { $0.id == row } }?.id
    }
    return state.currentMove
  }
}
/// Fields and command targets for the secondary page and its scrolled controls.
public struct ControlsScreen: Equatable, Sendable {
  public let packProgress: PackProgress?
  public let coach: Coach, bpm: Double?, elapsed: Int, logged: Int, planned: Int, addTarget: Int?,
    undoRow: Int?, currentRow: Int?, moves: [Move]
  /// Resolve current progress and allowable action targets at this phone time.
  public init(_ state: WorkoutState, now: Date) {
    coach = state.coach
    packProgress = state.packProgress
    bpm = state.heartRate
    elapsed = max(0, Int(now.timeIntervalSince(state.started)))
    let rows = state.moves.flatMap(\.rows).filter { !$0.warmup }
    logged = rows.filter { $0.status == .logged }.count
    planned = rows.count
    addTarget = state.canAdd ? ScreenProjection.addTarget(state, now: now) : nil
    undoRow = state.canUndo && state.restEnd.map { now < $0 } == true ? state.lastLoggedRow : nil
    currentRow = state.row?.id
    moves = state.moves
  }
}
/// One rest-over notification per session and logged row; retiming the same rest cannot replay it.
public struct RestSignal: Codable, Sendable {
  private var fired = Set<String>()
  private var lastStrongRow: String?
  /// Begin without a fired rest generation.
  public init() {}
  /// Consume a reached deadline once, even if the same rest is projected again.
  public mutating func due(_ state: WorkoutState, now: Date) -> Bool {
    guard let end = state.restEnd, let row = state.lastLoggedRow, state.summary == nil, now >= end
    else { return false }
    let identity = state.restIdentity ?? String(state.restGeneration)
    let rowKey = "\(state.session)/\(row)"
    let inserted = fired.insert("\(rowKey)/\(identity)").inserted
    if state.restIdentity == nil && lastStrongRow == rowKey {
      lastStrongRow = nil
      return false
    }
    lastStrongRow = state.restIdentity == nil ? nil : rowKey
    return inserted
  }
}
