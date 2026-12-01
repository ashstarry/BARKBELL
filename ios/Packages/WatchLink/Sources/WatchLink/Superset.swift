// SPDX-License-Identifier: AGPL-3.0-only
// Adapts openGym frontend/src/lib/supersetFlow.js (supersetFlowStep), history.js (supersetUnits) and workout-model.js
// (nextDropWeight) at e4a68a94 for the wrist's own prediction (b34, `docs/02` §5.57). The phone runs the same rules
// through OpenGymCore (`SupersetFlow`, `WorkoutModel.nextDropWeight`) in `TrainingSupersets.swift`; AppTests
// (`WatchSupersetAgreementTests`) run both over generated workouts and check that they always agree.
import Foundation

/// b34: a move's place in a superset, as the phone tags it ("A1", "A2"…). Absent for a move done on its own.
public struct SupersetTag: Codable, Equatable, Sendable {
  /// "A2".
  public var tag: String
  /// "A": the group's letter. Adjacent moves with the same letter are one superset (letters are unique per workout).
  public var group: String
  /// 1-based place in the group, and the group's size.
  public var member: Int, size: Int
  /// The pair is risky (two heavy barbell lifts, the same muscle, or both load the lower back).
  public var risky: Bool
  /// Seconds of rest after a round (the phone's `roundRest`: the superset's own rest, else the longest member's).
  public var roundRest: Int
  /// Seconds of reset between members inside a round (0: straight on, no rest).
  public var gap: Int
  public init(tag: String, group: String, member: Int, size: Int, risky: Bool, roundRest: Int, gap: Int) {
    self.tag = tag
    self.group = group
    self.member = member
    self.size = size
    self.risky = risky
    self.roundRest = roundRest
    self.gap = gap
  }
}

/// b34: how drops work on a move. Absent from older phones (the wrist then never shows or predicts a drop).
public struct DropRule: Codable, Equatable, Sendable {
  /// Each drop is this many percent lighter (0 reads as 20, openGym's default).
  public var percent: Int
  /// Drops planned after the move's last working set (the plan's finisher; 0: none).
  public var planned: Int
  /// The workout's weights are in pounds: drops land on a 5 lb grid; otherwise on a 2.5 kg grid.
  public var pounds: Bool
  /// The quiet "add a drop?" offer may follow the move's last set (never for cardio or timed moves).
  public var offers: Bool
  public init(percent: Int, planned: Int, pounds: Bool, offers: Bool) {
    self.percent = percent
    self.planned = planned
    self.pounds = pounds
    self.offers = offers
  }
}

/// b34: one weight drop hung on a set: its load in display units (signed for a body-weight move, like the row),
/// its amount, and whether it is logged.
public struct DropStep: Codable, Equatable, Sendable {
  public var weight: Double
  public var amount: Int
  public var logged: Bool
  public init(weight: Double, amount: Int, logged: Bool) {
    self.weight = weight
    self.amount = amount
    self.logged = logged
  }
}

/// b34: the quiet offer after a move's last set while its rest runs: one drop under `row`, at `weight`.
public struct DropOffer: Codable, Equatable, Sendable {
  public var row: Int
  public var weight: Double
  public init(row: Int, weight: Double) {
    self.row = row
    self.weight = weight
  }
}

/// b34: what the running rest is. Any string decodes (a later phone may send kinds this build does not know).
public struct RestKind: RawRepresentable, Codable, Hashable, Sendable {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  /// The one rest after a superset's round.
  public static let round = RestKind(rawValue: "round")
  /// The short reset between the members of a risky pair.
  public static let gap = RestKind(rawValue: "gap")
}

/// b34: what logging the current exercise's next set leads to inside a superset (the phone's `TrainingFlowPreview`).
public struct FlowHint: Codable, Equatable, Sendable {
  /// Straight on to this move (after `gap` seconds of reset; 0: no rest). Nil when the round ends.
  public var partner: Int?
  public var gap: Int
  /// The round ends: rest this long once, round `round` of `rounds`. Nil when a partner follows.
  public var roundRest: Int?
  public var round: Int, rounds: Int
  public init(partner: Int?, gap: Int, roundRest: Int?, round: Int, rounds: Int) {
    self.partner = partner
    self.gap = gap
    self.roundRest = roundRest
    self.round = round
    self.rounds = rounds
  }
}

/// The phone's superset order and drop arithmetic, for the wrist's prediction (no OpenGymCore on the watch).
public enum WristFlow {
  /// openGym `supersetUnits`: consecutive moves sharing a superset group, as index lists (a plain move is a unit of
  /// one).
  public static func units(_ moves: [Move]) -> [[Int]] {
    var units: [[Int]] = []
    for (i, move) in moves.enumerated() {
      if i > 0, let group = move.superset?.group, !group.isEmpty, moves[i - 1].superset?.group == group {
        units[units.count - 1].append(i)
      } else {
        units.append([i])
      }
    }
    return units
  }

  /// Done flags per move and row (logged or missed), warm-ups included — the phone's `doneFlags`.
  public static func done(_ moves: [Move]) -> [[Bool]] {
    moves.map { $0.rows.map { $0.status != .pending } }
  }

  /// Where the flow goes after a set of `from` (openGym `supersetFlowStep`).
  public struct Step: Equatable, Sendable {
    /// Every member is finished.
    public var unitDone: Bool
    /// No later member (in order) has work left: the round is over, rest once.
    public var roundDone: Bool
    /// The member to do next (spent members skipped, across the wrap); nil when the unit is done.
    public var next: Int?
    public init(unitDone: Bool, roundDone: Bool, next: Int?) {
      self.unitDone = unitDone
      self.roundDone = roundDone
      self.next = next
    }
  }

  /// openGym `supersetFlowStep`: nil for a unit of one or when `from` is not in the unit.
  public static func step(_ done: [[Bool]], unit: [Int], from: Int) -> Step? {
    guard unit.count > 1, let pos = unit.firstIndex(of: from) else { return nil }
    func work(_ i: Int) -> Bool { done.indices.contains(i) && done[i].contains(false) }
    if !unit.contains(where: work) { return Step(unitDone: true, roundDone: false, next: nil) }
    let wrapped = Array(unit[(pos + 1)...]) + Array(unit[...pos])
    return Step(
      unitDone: false, roundDone: !unit[(pos + 1)...].contains(where: work), next: wrapped.first(where: work))
  }

  /// openGym `nextDropWeight` as the phone runs it (`TrainingStore.nextDropKg`): `percent` lighter than `weight`
  /// (display units), on a 2.5 kg grid (5 lb for pounds), computed in kilograms exactly as the phone does and shown
  /// rounded to the gram like the phone's projection. A negative (assisted body-weight) load keeps its sign.
  public static func nextDrop(_ weight: Double, percent: Int, pounds: Bool) -> Double {
    let lb = 0.45359237
    let sign: Double = weight < 0 ? -1 : 1
    let previous = max(0, pounds ? abs(weight) * lb : abs(weight))
    let grid = pounds ? 5 * lb : 2.5
    let p = min(90, max(1, percent == 0 ? 20 : Double(percent)))
    let raw = previous * (1 - p / 100)
    let snapped = floor(raw / grid + 0.5) * grid
    let kg = floor(max(0, previous > 0 && snapped >= previous ? previous - grid : snapped) * 1000 + 0.5) / 1000
    let shown = pounds ? kg / lb : kg
    return sign * (shown * 1000).rounded() / 1000
  }

  /// What logging the current move's next open set leads to (the phone's `flowPreview`), or nil (no superset step,
  /// a drop chain running, a warm-up next). Reads the current move as the phone's cursor.
  public static func preview(_ state: WorkoutState) -> FlowHint? {
    guard state.dropRow == nil, let index = state.moves.firstIndex(where: { $0.id == state.currentMove }),
      let unit = units(state.moves).first(where: { $0.contains(index) }), unit.count > 1,
      let open = state.moves[index].rows.firstIndex(where: { $0.status == .pending }),
      !state.moves[index].rows[open].warmup
    else { return nil }
    var flags = done(state.moves)
    flags[index][open] = true
    guard let step = step(flags, unit: unit, from: index), !step.unitDone, let next = step.next else { return nil }
    if !step.roundDone {
      return FlowHint(
        partner: state.moves[next].id, gap: unit.map { state.moves[$0].superset?.gap ?? 0 }.max() ?? 0,
        roundRest: nil, round: 0, rounds: 0)
    }
    let work = state.moves.map { $0.rows.filter { !$0.warmup } }
    let rounds = unit.map { work[$0].count }.max() ?? 0
    let round = work[index].filter { $0.status != .pending }.count + 1
    return FlowHint(
      partner: nil, gap: 0, roundRest: state.moves[index].superset?.roundRest ?? state.moves[index].rest,
      round: min(round, rounds), rounds: rounds)
  }
}

// MARK: - The prediction (`WristLink.visible`): the phone's `logRow` → `flowAfterSet`, `logDrop`, `addDrop`, undo.

extension WorkoutState {
  /// The set whose drops are next (no rest between them): its move, row and the first open drop's index.
  public var dropTarget: (move: Move, row: SetRow, drop: Int)? {
    guard let id = dropRow, let move = moves.first(where: { $0.rows.contains { $0.id == id } }),
      let row = move.rows.first(where: { $0.id == id }), let open = row.drops?.firstIndex(where: { !$0.logged })
    else { return nil }
    return (move, row, open)
  }

  func locate(_ id: Int?) -> (move: Int, row: Int)? {
    guard let id else { return nil }
    for e in moves.indices {
      if let i = moves[e].rows.firstIndex(where: { $0.id == id }) { return (e, i) }
    }
    return nil
  }

  /// The phone's cursor as far as the wrist can tell: the drop chain's or the offer's move, else the current one.
  var phoneCursor: Int? {
    if let (e, _) = locate(dropRow) { return moves[e].id }
    if let (e, _) = locate(dropOffer?.row) { return moves[e].id }
    return currentMove
  }

  /// The port's rule for the current move: the phone's cursor when it has an open row, else the first move that has.
  mutating func settle(cursor: Int) {
    let open = { (m: Move) in m.rows.contains { $0.status == .pending } }
    currentMove = moves.first(where: { $0.id == cursor }).flatMap { open($0) ? $0.id : nil }
      ?? moves.first(where: open)?.id
  }

  /// The row is its move's last working set still standing (every other working row is done).
  func closes(_ e: Int, _ i: Int) -> Bool {
    let rows = moves[e].rows
    return !rows[i].warmup && !rows.indices.contains { $0 != i && !rows[$0].warmup && rows[$0].status == .pending }
  }

  /// The phone's `pruneSpotDrops`: open drops beyond the planned ones go (planned ones wait on the last working set).
  mutating func pruneSpotDrops(_ e: Int, _ i: Int) {
    let lastWork = moves[e].rows.lastIndex { !$0.warmup }
    let planned = lastWork == i ? moves[e].drop?.planned ?? 0 : 0
    let drops = moves[e].rows[i].drops ?? []
    let kept = drops.enumerated().filter { $0.element.logged || $0.offset < planned }.map(\.element)
    if kept != drops { moves[e].rows[i].drops = kept.isEmpty ? nil : kept }
  }

  /// The phone's `leaveDrops`: the chain ends without the rest of it.
  mutating func leaveDrops() {
    if let (e, i) = locate(dropRow) { pruneSpotDrops(e, i) }
    dropRow = nil
    dropOffer = nil
  }

  /// Later open drops follow what was really lifted (`weight`), each at `amount`.
  mutating func rebuildOpenDrops(_ e: Int, _ i: Int, from weight: Double, amount: Int) {
    guard let rule = moves[e].drop, var drops = moves[e].rows[i].drops else { return }
    var w = weight
    for k in drops.indices where !drops[k].logged {
      w = WristFlow.nextDrop(w, percent: rule.percent, pounds: rule.pounds)
      drops[k] = DropStep(weight: w, amount: amount, logged: false)
    }
    moves[e].rows[i].drops = drops
  }

  /// The phone's `afterSetOrDrops`: the superset step (with its rest) and the drop offer, given the ordinary rest
  /// already set. Returns the phone's cursor.
  mutating func afterSet(_ e: Int, _ i: Int, at: Date, failed: Bool, rest: inout (end: Date?, length: Int)) -> Int {
    var cursor = moves[e].id
    let row = moves[e].rows[i]
    if !row.warmup, let unit = WristFlow.units(moves).first(where: { $0.contains(e) }), unit.count > 1,
      let step = WristFlow.step(WristFlow.done(moves), unit: unit, from: e), !step.unitDone, let next = step.next
    {
      cursor = moves[next].id
      if !step.roundDone {
        let gap = unit.map { moves[$0].superset?.gap ?? 0 }.max() ?? 0
        if gap > 0 {
          rest = (at.addingTimeInterval(Double(gap)), gap)
          restKind = .gap
        } else {
          rest.end = nil
          straightOn = true
        }
      } else {
        let seconds = moves[e].superset?.roundRest ?? moves[e].rest
        rest = (at.addingTimeInterval(Double(seconds)), seconds)
        restKind = .round
      }
    }
    let drops = row.drops ?? []
    if !row.warmup, !failed, closes(e, i), cursor == moves[e].id, rest.end != nil, let rule = moves[e].drop,
      rule.offers, drops.count < WristFlow.dropLimit, drops.allSatisfy(\.logged)
    {
      dropOffer = DropOffer(
        row: row.id, weight: WristFlow.nextDrop(drops.last?.weight ?? row.weight, percent: rule.percent, pounds: rule.pounds))
    }
    return cursor
  }

  /// Ends a predicted log or drop the way the port does: no rest after the workout's last open row (a miss never
  /// rests), the offer and the rest's kind only with a rest, the rest's identity for the wrist's signal.
  mutating func finish(rest: (end: Date?, length: Int), cursor: Int, identity: String, noRest: Bool) {
    var rest = rest
    if noRest || !moves.contains(where: { $0.rows.contains { $0.status == .pending } }) { rest.end = nil }
    restEnd = rest.end
    if rest.end == nil {
      dropOffer = nil
      restKind = nil
    } else {
      restLength = rest.length
      restIdentity = identity
    }
    settle(cursor: cursor)
  }

  /// A set logged or missed on the wrist (`logRow` → `flowAfterSet`, then the port's own rest rules).
  mutating func predictLog(_ command: Command, weight: Double, amount: Int, missed: Bool) {
    guard let (e, i) = locate(command.row), moves[e].rows[i].status == .pending else { return }
    let at = max(command.at, started)
    if missed {
      moves[e].rows[i].status = .missed
    } else {
      moves[e].rows[i].weight = weight
      moves[e].rows[i].amount = amount
      moves[e].rows[i].status = .logged
    }
    moves[e].rows[i].loggedAt = at
    // The next set's window is the phone's to say (its length depends on the move).
    setEnd = nil
    dropOffer = nil
    restKind = nil
    straightOn = nil
    if dropRow != nil, dropRow != command.row { leaveDrops() }
    let row = moves[e].rows[i]
    var rest: (end: Date?, length: Int) = (at.addingTimeInterval(Double(moves[e].rest)), moves[e].rest)
    var cursor = moves[e].id
    if !missed, closes(e, i), row.drops?.contains(where: { !$0.logged }) == true {
      // Planned drops: rebuilt from what was really lifted, then the first one at once (no rest).
      let base = row.drops?.filter(\.logged) ?? []
      rebuildOpenDrops(e, i, from: base.last?.weight ?? row.weight, amount: row.amount)
      dropRow = row.id
      rest.end = nil
      straightOn = true
    } else {
      dropRow = nil
      if missed, let drops = row.drops { moves[e].rows[i].drops = drops.filter(\.logged).nilIfEmpty }
      cursor = afterSet(e, i, at: at, failed: missed, rest: &rest)
    }
    lastLoggedRow = missed ? nil : row.id
    finish(rest: rest, cursor: cursor, identity: command.restIdentity, noRest: missed)
  }

  /// The next open drop of the command's row logged on the wrist (`logDrop`).
  mutating func predictLogDrop(_ command: Command, weight: Double, amount: Int) {
    guard let (e, i) = locate(command.row), moves[e].rows[i].status == .logged,
      let k = moves[e].rows[i].drops?.firstIndex(where: { !$0.logged })
    else { return }
    let at = max(command.at, started)
    moves[e].rows[i].drops?[k] = DropStep(weight: weight, amount: amount, logged: true)
    rebuildOpenDrops(e, i, from: weight, amount: amount)
    setEnd = nil
    dropOffer = nil
    restKind = nil
    straightOn = nil
    lastLoggedRow = moves[e].rows[i].id
    var rest: (end: Date?, length: Int) = (nil, 0)
    var cursor = moves[e].id
    if moves[e].rows[i].drops?.contains(where: { !$0.logged }) == true {
      dropRow = moves[e].rows[i].id
      straightOn = true
    } else {
      dropRow = nil
      rest = (at.addingTimeInterval(Double(moves[e].rest)), moves[e].rest)
      cursor = afterSet(e, i, at: at, failed: false, rest: &rest)
    }
    finish(rest: rest, cursor: cursor, identity: command.restIdentity, noRest: false)
  }

  /// One drop hung under the command's row (`addDrop`): the rest ends, the drop is next.
  mutating func predictAddDrop(_ command: Command) {
    guard let (e, i) = locate(command.row), let rule = moves[e].drop else { return }
    let row = moves[e].rows[i]
    let drops = row.drops ?? []
    guard row.status == .logged, !row.warmup, drops.count < WristFlow.dropLimit, drops.allSatisfy(\.logged) else {
      return
    }
    let weight =
      dropOffer?.row == row.id
      ? dropOffer?.weight ?? 0 : WristFlow.nextDrop(drops.last?.weight ?? row.weight, percent: rule.percent, pounds: rule.pounds)
    moves[e].rows[i].drops = drops + [DropStep(weight: weight, amount: row.amount, logged: false)]
    dropRow = row.id
    dropOffer = nil
    restEnd = nil
    restKind = nil
    setEnd = nil
    straightOn = nil
    settle(cursor: moves[e].id)
  }
}

extension WristFlow {
  /// At most this many drops hang on one set (the phone's `dropLimit`).
  public static let dropLimit = 4
}

extension Array {
  fileprivate var nilIfEmpty: [Element]? { isEmpty ? nil : self }
}
