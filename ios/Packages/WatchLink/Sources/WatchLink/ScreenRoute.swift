// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Inputs common to W01–W36. Screen owners have no separate coach preference.
public struct ScreenContext: Equatable, Sendable {
  public var coach: Coach, pose: Pose, tier: Tier, language: Language
  public var waiting: Int, reachable: Bool, reducedLuminance: Bool
  /// Combine the phone-selected coach and language with local link and luminance state.
  public init(_ state: WorkoutState, pose: Pose, waiting: Int, reachable: Bool, reduced: Bool) {
    coach = state.coach
    self.pose = pose
    tier = state.tier
    language = state.language
    self.waiting = waiting
    self.reachable = reachable
    reducedLuminance = reduced
  }
}
/// Pending confirmation for a specified exit; offline confirmation has no authoritative preview.
public struct FinishScreen: Equatable, Sendable {
  public let exit: WorkoutExit, preview: FinishPreview?, unavailable: Bool
  /// Hide stale preview figures when the phone cannot currently confirm them.
  public init(exit: WorkoutExit, preview: FinishPreview?, reachable: Bool) {
    self.exit = exit
    self.preview = reachable ? preview : nil
    unavailable = !reachable
  }
}
/// Idle screen combines the dated phone plan with current phone reachability.
public struct TodayScreen: Equatable, Sendable {
  public var plan: WidgetState, reachable: Bool
  public var canStart: Bool { reachable && [.today, .late].contains(plan.mode) }
  /// Combine a dated plan with reachability for the idle/start action.
  public init(plan: WidgetState, reachable: Bool) {
    self.plan = plan
    self.reachable = reachable
  }
}

/// Current supplied phase, time left, round and optional sensor data for W29–W30.
public struct IntervalScreen: Equatable, Sendable {
  public let phase: IntervalPhase, secondsLeft: Int, round: Int, total: Int
  public let bpm: Double?, paused: Bool, countIn: Int?
  /// Project the active schedule at phone time; returns nil before its first boundary.
  public init?(schedule: IntervalSchedule, now: Date, bpm: Double?) {
    guard let (at, left) = schedule.current(at: now) else { return nil }
    phase = at.phase
    secondsLeft = left
    round = at.round
    total = at.total
    self.bpm = bpm
    paused = schedule.pausedOffset != nil
    let offset = schedule.offset(at: now)
    if let next = schedule.boundaries.first(where: { $0.offset > offset && $0.phase == .work }),
      (1...3).contains(next.offset - offset)
    {
      countIn = next.offset - offset
    } else {
      countIn = nil
    }
  }
}
/// Fixed word, pose, value and dwell time for a transient phone event.
public struct MomentScreen: Equatable, Sendable {
  public let coach: Coach, tier: Tier, pose: Pose, word: WristWord
  public let value: Double?, duration: TimeInterval, ofCards: Int?
  /// Project only event kinds with an actual splash duration.
  public init?(moment: Moment) {
    guard let duration = moment.kind.duration else { return nil }
    self.duration = duration
    coach = moment.coach
    tier = moment.tier
    value = moment.value
    ofCards = moment.kind == .card ? 3 : nil
    switch moment.kind {
    case .join:
      pose = .shout
      word = .join
    case .card:
      pose = .proud
      word = .card
    case .record:
      pose = .proud
      word = .record
    case .over30, .over120, .over240:
      pose = .shout
      word = moment.tier == .savage ? .moveIt : .hey
    default: return nil
    }
  }
}
/// Main idle routes before a session begins.
public enum IdleRoute: String, Sendable {
  case today, restDay, unreachable, idle
}
extension TodayScreen {
  public var route: IdleRoute {
    if plan.mode == .restDay { return .restDay }
    // Only a workout waiting to be started needs the phone; the streak page is as true without it.
    if [.today, .late].contains(plan.mode) { return reachable ? .today : .unreachable }
    return .idle
  }
}
