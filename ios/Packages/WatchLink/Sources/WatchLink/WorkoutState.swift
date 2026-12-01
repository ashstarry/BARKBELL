// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Coach selected on the phone; its raw value also identifies the corresponding artwork family.
public enum Coach: String, Codable, CaseIterable, Sendable { case mack, roxie, rocco, vera }
/// Phone director intensity used for fixed wrist words and incoming event metadata.
public enum Tier: String, Codable, Sendable { case chill, drill, savage }
/// Artwork pose selected by the screen model for the phone's current coach.
public enum Pose: String, Codable, Sendable {
  case idle, shout, waiting, proud, care, smirk, avatar
}
/// The two shipped wrist vocabularies.
public enum Language: String, Codable, Sendable {
  case english = "en-US"
  case spanish = "es"
}
/// Display unit for the load tile. Bodyweight disables load editing.
public enum LoadUnit: String, Codable, Sendable { case kg, lb, bodyweight }
/// Determines whether a crown detent adjusts reps by one or a hold by five seconds.
public enum AmountUnit: String, Codable, Sendable { case reps, seconds }
/// Authoritative state of a prescribed row, including a deliberate missed set.
public enum RowStatus: Int, Codable, Sendable { case pending, logged, missed }
/// Platform-neutral workout classification supplied by the phone for HealthKit configuration.
public enum HealthActivity: String, Codable, Sendable {
  case strength, running, walking, cycling, rowing, elliptical, stairClimbing, jumpRope, skiing,
    swimming, intervals, other
}
/// The two user-selectable wrist exits used for preview and final settlement.
public enum WorkoutExit: String, Codable, Sendable { case finish, unwell }

/// IDs are session-scoped compact identifiers. Never recycle a removed row's ID.
public struct SetRow: Codable, Equatable, Sendable {
  public let id: Int
  public var weight: Double
  public var amount: Int
  public var warmup = false
  public var status: RowStatus = .pending
  public var loggedAt: Date?
  public var addedBy: String?
  public var onTime = false
  public var startedAt: Date?
  /// b34 (optional, ignored by older decoders): the drops hung on this set, oldest first; nil for none.
  public var drops: [DropStep]?
  /// Initialize a pending row using display load and an amount in the move's units.
  public init(id: Int, weight: Double, amount: Int) {
    self.id = id
    self.weight = weight
    self.amount = amount
  }
}

/// Identified exercise with phone-supplied prescription, load choices and row identities.
public struct Move: Codable, Equatable, Sendable {
  public let id: Int
  public var name: String
  public var unit: LoadUnit
  public var amountUnit: AmountUnit
  /// Ordered choices supplied by the phone in display units. Never round arbitrary weights locally.
  public var loads: [Double]
  public var previousWeight: Double?
  public var previousAmount: Int?
  private var restSeconds: Int?
  /// The phone's prescribed rest, in seconds, for this move. Older plans use 90 s.
  public var rest: Int {
    get { restSeconds ?? 90 }
    set { restSeconds = max(0, newValue) }
  }
  /// b34 (optional, ignored by older decoders): the move's superset tag; nil when it is done on its own.
  public var superset: SupersetTag?
  /// b34 (optional, ignored by older decoders): how drops work on this move; nil from a phone without drop sets.
  public var drop: DropRule?
  enum CodingKeys: String, CodingKey {
    case id, name, unit, amountUnit, loads, previousWeight, previousAmount, rows
    case restSeconds = "rest"
    case superset, drop
  }
  public var rows: [SetRow]
  /// Keep the phone's row order and exact loadable choices for this exercise.
  public init(
    id: Int, name: String, unit: LoadUnit, amountUnit: AmountUnit, loads: [Double], rows: [SetRow]
  ) {
    self.id = id
    self.name = name
    self.unit = unit
    self.amountUnit = amountUnit
    self.loads = loads
    self.rows = rows
  }
}

/// Phone-calculated confirmation figures, including whether the pack will be void.
public struct FinishPreview: Codable, Equatable, Sendable {
  public var counted, planned, cards: Int
  public var voidPack: Bool
  /// Return the phone's counted rows, plan size, earned cards and void warning together.
  public init(counted: Int, planned: Int, cards: Int, voidPack: Bool) {
    self.counted = counted
    self.planned = planned
    self.cards = cards
    self.voidPack = voidPack
  }
}
/// Phone-calculated progress of today's pack before settlement.
public struct PackProgress: Codable, Equatable, Sendable {
  public var fraction: Double, revealed: Int, goldPending: Bool
  /// Report authoritative fractional progress and card count for the current pack.
  public init(fraction: Double, revealed: Int, goldPending: Bool) {
    self.fraction = fraction
    self.revealed = revealed
    self.goldPending = goldPending
  }
}
/// Confirmed phone receipt for a finished workout, with optional measured heart rate.
public struct Summary: Codable, Equatable, Sendable {
  public var elapsed = 0, logged = 0, byPlan = 0, cards = 0, packs = 0, streak = 0
  public var volume = 0.0
  public var averageHeartRate: Double?
  public var goldPack = false
  public var exit: WorkoutExit = .finish
  /// Create a zero-count receipt to populate from confirmed phone results.
  public init() {}
}
/// Steady or timed cardio finisher; elapsed and goal are workout seconds.
public struct Cardio: Codable, Equatable, Sendable {
  public var name: String
  public var elapsed: Int
  public var goal: Int
  public var interval: IntervalSchedule?
  /// Device report 2026-11-29 (optional, ignored by older decoders): while the cardio runs, the phone-clock instant
  /// from which it has counted without a break (its start, earlier running time taken off), so the wrist counts the
  /// seconds itself between snapshots; nil while it is paused or not begun (`elapsed` then stands still).
  public var runningSince: Date?
  /// The seconds to show at phone time `now`: counted on from `runningSince` while it runs, never below the
  /// phone's own `elapsed`.
  public func elapsed(at now: Date) -> Int {
    guard let runningSince else { return elapsed }
    return max(elapsed, Int(now.timeIntervalSince(runningSince)))
  }
  /// Supply a timed schedule for interval cardio, or only elapsed/goal seconds for steady cardio.
  public init(name: String, elapsed: Int, goal: Int, interval: IntervalSchedule? = nil) {
    self.name = name
    self.elapsed = elapsed
    self.goal = goal
    self.interval = interval
  }
}
/// The phone's projection. Heart rate is consumed by controls and cardio, never by set or rest tiles.
public struct WorkoutState: Codable, Equatable, Sendable {
  public var session: UUID
  public var revision: UInt64 = 0
  public var name: String
  public var running = true
  public var coach: Coach
  public var tier: Tier = .drill
  public var language: Language = .english
  public private(set) var createdAt: Date?
  public var started: Date
  public var moves: [Move]
  public var currentMove: Int?
  public var lastLoggedRow: Int?
  public var restEnd: Date?
  public var restIdentity: String?
  public var restGeneration: UInt64 = 0
  public var restLength = 90
  public var canUndo = false
  public var canAdd = true
  public var cardioCompletedAt: Date?
  public var cardio: Cardio?
  public var heartRate: Double?
  public var healthActivity: HealthActivity?
  public var activeEnergyKcal: Double?
  public var summary: Summary?
  public var packProgress: PackProgress?
  public var preview: FinishPreview?
  /// TASK-027 (optional, ignored by older decoders): when the time the next set should take runs out, i.e. the rest's
  /// end plus that time. The phone's clock is paper white from `restEnd` to here, then counts "+m:ss" from here.
  /// TASK-030: with no `restEnd` (no set of the workout logged yet), the end of the first set's window; that window
  /// is forgiving: the phone's clock stays paper white and counts "+m:ss" up from here, never yellow or red.
  /// Device report 2026-11-29: with no `restEnd` after a GO (the wrist's `begin` or the phone's own tap), the end of
  /// the window that began at that GO; white, then yellow and red as after a rest. Which of the two it is follows
  /// from the rows: the forgiving one only while nothing of the workout is logged (`SetClock`).
  public var setEnd: Date?
  /// TASK-027 (optional, ignored by older decoders): true while the workout is paused on the phone (no rest is sent
  /// meanwhile); nil otherwise.
  public var paused: Bool?
  /// b34 (optional, ignored by older decoders): the set whose drops are next, with no rest between them; nil
  /// otherwise. An older watch keeps following `currentMove` (the next open set) and never sees the drop.
  public var dropRow: Int?
  /// b34 (optional, ignored by older decoders): the quiet "DROP 37.5?" offer after a move's last set while its rest
  /// runs.
  public var dropOffer: DropOffer?
  /// b34 (optional, ignored by older decoders): what the running rest is (a superset's round rest, a risky pair's
  /// reset); nil for the ordinary rest and with no rest.
  public var restKind: RestKind?
  /// b34 (optional, ignored by older decoders): what logging the current set leads to inside a superset.
  public var flow: FlowHint?
  /// b34 (optional, ignored by older decoders): the phone decodes `Action.logDrop` / `.addDrop`. The wrist never
  /// queues those for a phone that does not say so: an older phone could not decode the message at all.
  public var canDrop: Bool?
  /// b34 (optional, ignored by older decoders): the open set's window began at the latest log, with no rest between
  /// (a superset partner straight on, or a drop chain); nil or false otherwise.
  public var straightOn: Bool?
  /// Start a projection with the first supplied move selected.
  public init(session: UUID, name: String, coach: Coach, started: Date, moves: [Move]) {
    self.session = session
    self.name = name
    self.coach = coach
    self.createdAt = started
    self.started = started
    self.moves = moves
    currentMove = moves.first?.id
  }
  public var move: Move? { moves.first { $0.id == currentMove } }
  public var row: SetRow? { move?.rows.first { $0.status == .pending } }
  public var allWorkLogged: Bool {
    moves.flatMap(\.rows).filter { !$0.warmup }.allSatisfy { $0.status == .logged }
  }
}
