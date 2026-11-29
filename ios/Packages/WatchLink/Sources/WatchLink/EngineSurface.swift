// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

public enum HealthAccess: String, Sendable { case unknown, notAsked, granted, denied }

/// Presentation policy for the terminal result of a still-pending command.
public struct RefusalPresentation {
  private var value: Rejection?
  public private(set) var expires: Date?
  public init() {}
  public func current(at now: Date) -> Rejection? { expires.map { now < $0 } == true ? value : nil }
  public mutating func handle(_ why: Rejection, action: Action, now: Date) -> WorkoutExit? {
    switch (action, why) {
    case (.adjustRest, .staleRestDeadline), (.log, .alreadyLogged): return nil
    case (.finish(let exit, _), .needsPreview), (.finish(let exit, _), .stalePreview):
      return exit
    default:
      value = why
      expires = now.addingTimeInterval(3)
      return nil
    }
  }
}
