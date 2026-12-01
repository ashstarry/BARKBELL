// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Modes shared by all complication families and the one Smart Stack widget.
public enum WidgetMode: String, Codable, Sendable {
  case today, restDay, live, rest, done, late, idle
}
/// Property-list values only, shared through the watch App Group.
public struct WidgetState: Codable, Equatable, Sendable {
  public var sessionID: UUID?
  public var mode: WidgetMode = .idle
  public var name = "", moves = 0, minutes = 0, setsDone = 0, planned = 0
  public var nextWorkout: String?, nextTrainingDay: Date?
  public var restDeadline: Date?, nextSet = "", streak = 0, packsWaiting = 0
  public var coach: Coach = .mack, pose: Pose = .avatar, language: Language = .english
  public var nextMove = "", nextWeight: Double?, nextUnit: LoadUnit = .kg
  public var nextAmount = 0, nextAmountUnit: AmountUnit = .reps, restLength = 0
  public var elapsedStart: Date?, cardsRevealed = 0
  /// b34: what the next set is besides its numbers: its superset tag ("A1") or its drop ("DROP 1" is 1); nil and 0
  /// for an ordinary set.
  public var nextTag: String?, nextDrop = 0
  private enum CodingKeys: String, CodingKey {
    case sessionID, mode, name, moves, minutes, setsDone, planned, nextWorkout, nextTrainingDay,
      restDeadline, nextSet, streak, packsWaiting, coach, pose, language, updated, expectedTraining,
      lateAt
    case nextMove, nextWeight, nextUnit, nextAmount, nextAmountUnit, restLength, elapsedStart,
      cardsRevealed, nextTag, nextDrop
  }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.init(updated: try c.decode(Date.self, forKey: .updated))
    sessionID = try c.decodeIfPresent(UUID.self, forKey: .sessionID)
    mode = try c.decodeIfPresent(WidgetMode.self, forKey: .mode) ?? mode
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? name
    nextWorkout = try c.decodeIfPresent(String.self, forKey: .nextWorkout)
    nextSet = try c.decodeIfPresent(String.self, forKey: .nextSet) ?? nextSet
    nextMove = try c.decodeIfPresent(String.self, forKey: .nextMove) ?? nextMove
    moves = try c.decodeIfPresent(Int.self, forKey: .moves) ?? moves
    minutes = try c.decodeIfPresent(Int.self, forKey: .minutes) ?? minutes
    setsDone = try c.decodeIfPresent(Int.self, forKey: .setsDone) ?? setsDone
    planned = try c.decodeIfPresent(Int.self, forKey: .planned) ?? planned
    streak = try c.decodeIfPresent(Int.self, forKey: .streak) ?? streak
    packsWaiting = try c.decodeIfPresent(Int.self, forKey: .packsWaiting) ?? packsWaiting
    nextAmount = try c.decodeIfPresent(Int.self, forKey: .nextAmount) ?? nextAmount
    restLength = try c.decodeIfPresent(Int.self, forKey: .restLength) ?? restLength
    cardsRevealed = try c.decodeIfPresent(Int.self, forKey: .cardsRevealed) ?? cardsRevealed
    nextTrainingDay = try c.decodeIfPresent(Date.self, forKey: .nextTrainingDay)
    restDeadline = try c.decodeIfPresent(Date.self, forKey: .restDeadline)
    expectedTraining = try c.decodeIfPresent(Date.self, forKey: .expectedTraining)
    lateAt = try c.decodeIfPresent(Date.self, forKey: .lateAt)
    elapsedStart = try c.decodeIfPresent(Date.self, forKey: .elapsedStart)
    coach = try c.decodeIfPresent(Coach.self, forKey: .coach) ?? coach
    pose = try c.decodeIfPresent(Pose.self, forKey: .pose) ?? pose
    language = try c.decodeIfPresent(Language.self, forKey: .language) ?? language
    nextUnit = try c.decodeIfPresent(LoadUnit.self, forKey: .nextUnit) ?? nextUnit
    nextAmountUnit =
      try c.decodeIfPresent(AmountUnit.self, forKey: .nextAmountUnit) ?? nextAmountUnit
    nextWeight = try c.decodeIfPresent(Double.self, forKey: .nextWeight)
    nextTag = try c.decodeIfPresent(String.self, forKey: .nextTag)
    nextDrop = try c.decodeIfPresent(Int.self, forKey: .nextDrop) ?? nextDrop
  }
  /// An old finished workout must not overwrite tomorrow's plan when the engine wakes.
  public static func showsTraining(_ state: WorkoutState, at now: Date, calendar: Calendar) -> Bool
  {
    if state.running { return true }
    guard let summary = state.summary else { return false }
    let finished = state.started.addingTimeInterval(Double(summary.elapsed))
    return calendar.isDate(finished, inSameDayAs: now)
  }
  public mutating func applyTraining(_ state: WorkoutState, at now: Date) {
    nextMove = ""
    nextWeight = nil
    nextUnit = .kg
    nextAmount = 0
    nextAmountUnit = .reps
    restLength = 0
    elapsedStart = nil
    nextSet = ""
    nextTag = nil
    nextDrop = 0
    cardsRevealed = max(0, min(3, state.summary?.cards ?? state.packProgress?.revealed ?? 0))
    guard state.running else { return }
    elapsedStart = state.started
    if let end = state.restEnd, end > now { restLength = state.restLength }
    if let target = state.dropTarget, let open = target.row.drops?[target.drop] {
      // b34: a drop is next (no rest): its load and amount, "DROP 1".
      let m = target.move
      nextMove = m.name
      nextWeight = m.unit == .bodyweight ? (open.weight == 0 ? nil : open.weight) : open.weight
      nextUnit = m.unit
      nextAmount = open.amount
      nextAmountUnit = m.amountUnit
      nextDrop = target.drop + 1
      nextSet = "\(m.name) · \(open.weight) × \(open.amount)"
    } else if let m = state.move, let r = state.row {
      nextTag = r.warmup ? nil : m.superset?.tag
      nextMove = m.name
      // b29: a body-weight row carries its signed added load (+10 = "BW+10"); plain BW stays nil.
      nextWeight = m.unit == .bodyweight ? (r.weight == 0 || m.amountUnit == .seconds ? nil : r.weight) : r.weight
      nextUnit = m.unit
      nextAmount = r.amount
      nextAmountUnit = m.amountUnit
      nextSet = "\(m.name) · \(r.weight) × \(r.amount)"
    }
  }
  public var updated: Date, expectedTraining: Date?, lateAt: Date?
  /// Create a plain idle state stamped with the supplied update time.
  public init(updated: Date) { self.updated = updated }
  /// Derive the current mode and pose, expiring yesterday's idle state at local midnight.
  public func projected(at date: Date, calendar: Calendar) -> WidgetState {
    var result = self
    if [.today, .restDay, .late, .done].contains(mode)
      && !calendar.isDate(updated, inSameDayAs: date)
    {
      result.mode = .idle
      result.pose = .avatar
      result.name = ""
      result.moves = 0
      result.minutes = 0
      result.restDeadline = nil
      result.nextSet = ""
      result.nextMove = ""
      result.nextWeight = nil
      result.nextUnit = .kg
      result.nextAmount = 0
      result.nextAmountUnit = .reps
      result.restLength = 0
      result.elapsedStart = nil
      result.cardsRevealed = 0
      result.nextTag = nil
      result.nextDrop = 0
      result.setsDone = 0
      result.planned = 0
    } else if mode == .today, let lateAt, date > lateAt {
      result.mode = .late
      result.pose = .shout
    } else if mode == .rest, let restDeadline, date >= restDeadline {
      result.restLength = 0
      result.mode = .live
      result.pose = .idle
    }
    return result
  }
}
/// Tracks actual publication, not attempts; coalesces identical plans and respects local-day budget.
public struct WidgetPushBudget: Codable, Sendable {
  private var day: Date?, last: WidgetState?, count = 0
  /// Begin a fresh publication budget.
  public init() {}
  /// Reserve one daily publication only when a plan change or local-day rollover merits it.
  public mutating func shouldPublish(_ state: WidgetState, now: Date, calendar: Calendar) -> Bool {
    let current = calendar.startOfDay(for: now)
    if day != current {
      day = current
      count = 0
      last = nil
    }
    var comparison = state
    comparison.updated = last?.updated ?? state.updated
    guard count < 30, comparison != last else { return false }
    count += 1
    last = state
    return true
  }
}
