// SPDX-License-Identifier: AGPL-3.0-only
// Screen fixtures exist only in Debug and in the admin build (never in the normal Release app).
#if DEBUG || BARKBELL_ADMIN
import CardEngine
import DesignSystem
import OpenGymCore
import SwiftUI

/// b34 screen fixtures (`b34_superset_dropset_v4.html`): the logger with supersets and drop sets, drawn by the real
/// `LoggerSurface` with a frozen clock. Launch with `-ui-fixture logger.<state>` (the mock-up's phone ids).
///
/// SEAM: the session, the rest clock and the plate stack are fixture data, not the training store. The exercise
/// catalogue (names, muscles), artwork and copy come from the app.
struct LoggerPairFixture: View {
  enum State: String, CaseIterable {
    /// Superset (barbell squat A1 + barbell hip thrust A2, a risky pair the user kept): A1's set under way with the
    /// coach's line; A2 in the 0:30 reset; the round's rest back on A1; round 4, A2 alone. `S2`: a calm pair straight
    /// on to A2 (SWITCH!, "A2 · NO REST").
    case S1r, S2r, S3r, S4r, S2
    /// Drops on the spot (lever leg extension): a middle set (today), the chip after the last set, the coach's invite,
    /// the rest over (no chip), a drop added, two drops logged.
    case M1, M2, M2o, M3, M4, M5
    /// Planned drops: waiting dashed under the last set; under way after it.
    case PL2, PL3c
    /// The number sheet for a drop.
    case O4
    /// A quick workout the builder paired (cable curl A1 + cable pushdown A2), right after its start.
    case P3
  }

  let state: State
  @Environment(TrainingStore.self) private var store
  @Environment(\.locale) private var locale
  @SwiftUI.State private var editing = false
  @SwiftUI.State private var draft = LoggerDraft()

  static var now: Date { LoggerFixture.now }

  var body: some View {
    let (session, entry) = Self.session(state)
    let machine = ["0585", "0868"].contains(entry.exerciseID)
    let model = LoggerModel.make(
      session: session, entry: entry, catalogue: { store.catalogue[$0] }, unit: .lb,
      plates: machine ? nil : LoggerFixture.plates(for: entry), deckIDs: ["2", "1", "3"],
      liveCards: state == .P3 ? [] : ["2", "1"], sound: Self.sound(state), shakes: 0, locale: locale,
      pairGap: state == .P3 ? 0 : 30)
    return ZStack {
      BBColor.background.ignoresSafeArea()
      LoggerSurface(model: model, actions: LoggerActions(editDrop: { _ in editing = true })) {
        if let key = Self.coachKey(state) {
          LoggerCoachBubble(coach: "mack", text: coachText(key))
        }
      }
    }
    .environment(\.loggerClock, .frozen(Self.now))
    .accessibilityIdentifier("fixture.logger." + state.rawValue)
    .sheet(isPresented: $editing) {
      LoggerNumberSheet(
        draft: $draft, selected: .weight, failed: false, unit: .lb, timed: false, title: "logger.drop.title",
        note: WorkoutCopy.text("logger.drop.after", locale, "100 × 8"), cancel: { editing = false }, save: { editing = false })
    }
    .onAppear {
      guard state == .O4 else { return }
      draft.load = "80"
      draft.reps = "8"
      editing = true
    }
  }

  private func coachText(_ key: String) -> String {
    key == "coach.superset.quick"
      ? WorkoutCopy.text(key, locale, "20", Self.capitalized(WorkoutCopy.exercise(store.catalogue["0868"], locale)),
                         WorkoutCopy.exercise(store.catalogue["0201"], locale))
      : WorkoutCopy.text(key, locale)
  }
  private static func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

  /// The strip line a state shows.
  static func coachKey(_ state: State) -> String? {
    switch state {
    case .S1r: "coach.superset.heavy"
    case .M2o: "coach.drop.invite.chill"
    case .PL3c: "coach.drop.planned"
    case .P3: "coach.superset.quick"
    default: nil
    }
  }

  static func sound(_ state: State) -> String? {
    switch state {
    case .S3r, .S4r, .M1, .M2, .M2o, .M3: "CLANG!"
    case .S2: "logger.sfx.switch"
    case .M5: "logger.sfx.burn"
    default: nil
    }
  }

  private static func lb(_ pounds: Double) -> Double { Mass(pounds, unit: .lb).kilograms }

  static func session(_ state: State) -> (TrainingSessionView, TrainingEntryView) {
    let id = { (n: Int) in UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
    let logged = now.addingTimeInterval(-60)
    func row(_ n: Int, _ pounds: Double, reps: Int, warm: Bool = false, done: Bool, pr: Bool = false, last: (Double, Int)? = nil,
             drops: [SetDrop] = []) -> TrainingSetView {
      var view = TrainingSetView(
        id: id(n), kg: lb(pounds), reps: reps, isWarmup: warm, isFailed: false, completedAt: done ? logged : nil, isPR: pr,
        previousKg: last.map { lb($0.0) }, previousReps: last?.1)
      view.drops = drops
      return view
    }
    func drop(_ pounds: Double, _ reps: Int, _ done: Bool) -> SetDrop { SetDrop(kg: lb(pounds), reps: reps, done: done) }
    func entry(_ n: Int, _ exerciseID: String, _ rows: [TrainingSetView], badge: (String, Int, Bool)? = nil, note: String = "",
               finisher: Int = 0) -> TrainingEntryView {
      let work = rows.first { !$0.isWarmup }
      var e = TrainingEntryView(
        id: id(n), exerciseID: exerciseID, note: note, rows: rows, targetKg: work?.kg ?? 0, targetReps: work?.reps ?? 8,
        previousKg: work?.previousKg, previousReps: work?.previousReps, timed: false)
      if let (group, member, risky) = badge {
        e.superset = SupersetBadge(tag: "A\(member)", letter: "A", member: member, size: 2, group: group, risky: risky)
      }
      e.finisherDrops = finisher
      return e
    }

    var entries: [TrainingEntryView]
    var current: TrainingEntryView
    var rest: Date? = nil
    var lastLogged: Date? = logged
    var setFrom: Date? = nil
    var restKind: String? = nil
    var flow: TrainingFlowPreview? = nil
    var dropRow: UUID? = nil
    var dropOffer: TrainingDropOffer? = nil
    var next: TrainingNextSet? = nil
    var started: TimeInterval = -(14 * 60 + 26)
    var pack: (Double, Int) = (0.14, 0)
    var undoable: UUID? = nil

    switch state {
    case .S1r, .S2r, .S3r, .S4r, .S2:
      // The squat: WARM and set 1 (a PR) in; the hip thrust: 4 × 185 × 10.
      let risky = state != .S2
      let squatDone = [.S1r: 2, .S2r: 3, .S2: 3, .S3r: 3, .S4r: 4][state] ?? 2
      let thrustDone = [.S1r: 1, .S2r: 1, .S2: 1, .S3r: 2, .S4r: 3][state] ?? 0
      let squatRows = [
        row(1, 135, reps: 8, warm: true, done: squatDone > 0, last: (135, 8)),
        row(2, 205, reps: 8, done: squatDone > 1, pr: true),
        row(3, 205, reps: 8, done: squatDone > 2, last: (195, 8)),
        row(4, 205, reps: 8, done: squatDone > 3, last: (195, 7)),
      ]
      let thrustRows = (0..<4).map { i in
        row(201 + i, 185, reps: 10, done: i < thrustDone, last: (i == 0 ? 175 : 180, 10))
      }
      let squat = entry(100, "3593", squatRows, badge: ("g1", 1, risky), note: "Rack: hole 14")
      let thrust = entry(200, "1060", thrustRows, badge: ("g1", 2, risky), note: state == .S4r ? "Rack: hole 14" : "")
      entries = [squat, thrust]
      // The latest logged set: A1's right before the flip to A2, otherwise A2's.
      undoable = state == .S2r || state == .S2 ? squatRows[squatDone - 1].id : thrustRows[thrustDone - 1].id
      switch state {
      case .S1r:
        // Set 2 under way after the rest ran out 42 s ago (the set's 1:34 window shows 0:52); logging it leads to A2
        // after the pair's 0:30 reset.
        current = squat
        rest = now.addingTimeInterval(-42)
        flow = .partner(entryID: thrust.id, gap: 30)
        next = TrainingNextSet(entryID: squat.id, rowID: squatRows[2].id, index: 2, total: 3, warmup: false, seconds: 94)
        pack = (0.14, 0)
      case .S2r:
        current = thrust
        rest = now.addingTimeInterval(24)
        lastLogged = now.addingTimeInterval(-6)
        restKind = "gap"
        flow = .roundRest(seconds: 120, round: 2, rounds: 4)
        next = TrainingNextSet(entryID: thrust.id, rowID: thrustRows[1].id, index: 2, total: 4, warmup: false, seconds: 94)
      case .S2:
        // A1 logged 36 s ago and straight on to A2: the set clock from that moment (0:58 of its 1:34).
        current = thrust
        lastLogged = now.addingTimeInterval(-36)
        setFrom = lastLogged
        flow = .roundRest(seconds: 120, round: 2, rounds: 4)
        next = TrainingNextSet(entryID: thrust.id, rowID: thrustRows[1].id, index: 2, total: 4, warmup: false, seconds: 94)
      case .S3r:
        current = squat
        rest = now.addingTimeInterval(94)
        lastLogged = now.addingTimeInterval(-26)
        restKind = "round"
        flow = .partner(entryID: thrust.id, gap: 30)
        next = TrainingNextSet(entryID: squat.id, rowID: squatRows[3].id, index: 3, total: 3, warmup: false, seconds: 94)
      default:
        // S4r: the squat had 3 sets, the thrust 4: round 4 is the thrust alone.
        current = thrust
        rest = now.addingTimeInterval(41)
        lastLogged = now.addingTimeInterval(-79)
        next = TrainingNextSet(entryID: thrust.id, rowID: thrustRows[3].id, index: 4, total: 4, warmup: false, seconds: 94)
      }

    case .P3:
      let curlRows = [
        row(1, 30, reps: 12, warm: true, done: false, last: (25, 12)),
        row(2, 50, reps: 12, done: false),
        row(3, 50, reps: 12, done: false, last: (45, 12)),
        row(4, 50, reps: 12, done: false, last: (45, 12)),
      ]
      let pushRows = (0..<3).map { i in row(301 + i, 40, reps: 12, done: false) }
      let curl = entry(100, "0868", curlRows, badge: ("g2", 1, false))
      let push = entry(300, "0201", pushRows, badge: ("g2", 2, false))
      entries = [curl, push]
      current = curl
      lastLogged = nil
      started = -95
      pack = (0, 0)
      next = TrainingNextSet(entryID: curl.id, rowID: curlRows[0].id, index: 1, total: 1, warmup: true, seconds: 94)

    default:
      // The lever leg extension, then the hip thrust.
      let rowsIn = state == .M1 ? 3 : state == .PL2 ? 2 : 4
      var drops: [SetDrop] = []
      switch state {
      case .PL2: drops = [drop(80, 8, false), drop(65, 8, false)]
      case .PL3c: drops = [drop(80, 8, false), drop(65, 8, false)]
      case .M4, .O4: drops = [drop(80, 8, false)]
      case .M5: drops = [drop(80, 6, true), drop(60, 6, true)]
      default: break
      }
      let leRows = [
        row(1, 50, reps: 10, warm: true, done: rowsIn > 0, last: (50, 10)),
        row(2, 100, reps: 8, done: rowsIn > 1, last: (95, 8)),
        row(3, 100, reps: 8, done: rowsIn > 2, last: (95, 8)),
        row(4, 100, reps: 8, done: rowsIn > 3, last: (95, 7), drops: drops),
      ]
      let le = entry(100, "0585", leRows, note: "Rack: hole 14", finisher: state == .PL2 || state == .PL3c ? 2 : 0)
      let thrust = entry(200, "1060", (0..<4).map { i in row(201 + i, 185, reps: 10, done: false, last: (180, 10)) })
      entries = [le, thrust]
      current = le
      undoable = leRows[rowsIn - 1].id
      switch state {
      case .M1, .M2, .M2o:
        rest = now.addingTimeInterval(47)
        if state != .M1 { dropOffer = TrainingDropOffer(rowID: leRows[3].id, kg: lb(80)) }
        if state == .M1 {
          next = TrainingNextSet(entryID: le.id, rowID: leRows[3].id, index: 3, total: 3, warmup: false, seconds: 94)
        }
      case .M3:
        rest = now.addingTimeInterval(-30)
      case .M4, .O4, .PL3c:
        // The drop is next, no rest: its clock from the set's tick 3 s ago (0:30 of 0:33).
        lastLogged = now.addingTimeInterval(-3)
        setFrom = lastLogged
        dropRow = leRows[3].id
        next = TrainingNextSet(entryID: le.id, rowID: leRows[3].id, index: 3, total: 3, warmup: false, seconds: 33,
                               drop: 0, plannedDrops: state == .PL3c ? 2 : 0)
      case .M5:
        rest = now.addingTimeInterval(112)
        lastLogged = now.addingTimeInterval(-8)
        // The quiet chip comes back with the rest after the drops (another drop can still follow).
        dropOffer = TrainingDropOffer(rowID: leRows[3].id, kg: lb(50))
      default:
        // PL2: set 2 under way after the rest ran out (0:52 of 1:34).
        rest = now.addingTimeInterval(-42)
        next = TrainingNextSet(entryID: le.id, rowID: leRows[2].id, index: 2, total: 3, warmup: false, seconds: 94)
      }
    }

    let session = TrainingSessionView(
      id: id(1000), name: "Leg day", startedAt: now.addingTimeInterval(started),
      entries: entries, current: current, restDeadline: rest, lastLoggedAt: lastLogged, forgottenDeadline: nil,
      progress: pack.0, lockedPacks: false, milestones: pack.1 > 0 ? [.workout] : [], deckLocked: true, cardioMinutes: 0,
      suggestedCardio: "inclineWalk", cardioStartedAt: nil, cardioDone: false, cardioElapsedSeconds: 0, cardioPaused: false,
      score: nil, cardioSpeedKPH: nil, cardioIncline: nil, cardioResistance: nil, cardioGoalSeconds: 600,
      cardsGained: pack.1, cardioContinuesPrevious: false, undoableSetID: undoable, nextSet: next, setFrom: setFrom,
      dropRow: dropRow, dropOffer: dropOffer, restKind: restKind, flow: flow)
    return (session, current)
  }
}
#endif
