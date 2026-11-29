import CardEngine
// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

private struct CohortState {
  var binder = CardCollection()
  var ledger: RewardLedger
  var rng: SeededCardGenerator
  var packs = 3, cards = 9, fired = 0, workouts = 0, ranks = 0
  init(_ economy: Int, seed: UInt64, catalog: CardCatalog, profile: Profile, ladder: WeeklyRankLadder) throws {
    let schedule: WorkoutPackSchedule? = economy == 2 ? nil :
      economy == 0 ? .standard : .init(firstProgress:nil,secondProgress:nil)
    ledger = RewardLedger(simulationSchedule:schedule,ladder:ladder)
    rng = SeededCardGenerator(seed: seed)
    _ = try PackOpener(catalog: catalog).starter(focus: [], collection: &binder, using: &rng)
    if let rarity = profile.wish {
      binder.wish(
        for: catalog.cards.first { $0.rarity == rarity && binder.progress($0.id).star == nil })
    }
  }
  mutating func open(_ pack: Pack, catalog: CardCatalog) throws {
    let pulls = PackOpener(catalog:catalog).open(pack, collection:&binder, using:&rng)
    packs += 1
    cards += pulls.count
  }
}
private struct Sample {
  let packs, cards, owned, two, three, fired, workouts, ranks: Int
  let score: Double
}
private struct HistoryRow { let day: Int, volume: Double, upper: Double }

private func batch(
  _ args: Arguments, _ profile: Profile, _ profileID: Int, _ userIDs: Range<Int>, _ dates: [Date],
  _ cal: Calendar
) throws -> [[[Sample]]] {
  let catalog = try CardCatalog()
  let plan = try RealPlan(profile: profile)
  let picker = try WorkoutDeckPicker(catalog)
  var cells = Array(repeating: Array(repeating: [Sample](), count: args.weeks), count: 3)
  let schedule = dates.indices.filter { profile.weekdays.contains($0 % 7 + 1) }.map { dates[$0] }
  let monthEnds = Set(
    dates.indices.filter { i in
      cal.component(.month, from: dates[i])
        != cal.component(.month, from: cal.date(byAdding: .day, value: 1, to: dates[i])!)
    })
  let ids = dates.map { day in
    UUID(
      uuidString: String(
        format: "00000000-0000-0000-0000-%012llx", Int64(day.timeIntervalSince1970)))!
  }
  for user in userIDs {
    var seeds = SeededCardGenerator(
      seed: args.seed &+ UInt64(profileID) * 0x1_0000_0000 &+ UInt64(user))
    var behavior = SeededCardGenerator(seed: seeds.next())
    let cardSeed = seeds.next()
    var states = try (0..<3).map {
      try CohortState($0, seed: cardSeed, catalog: catalog, profile: profile, ladder:args.ladder)
    }
    var streak = 0
    var perfect = true
    var attendance: [Date: Attendance] = [:]
    var loads: [String: Double] = [:]
    var last: [String: (Double, Int)] = [:]
    var history: [String: [HistoryRow]] = [:]
    for (i, day) in dates.enumerated() {
      let weekday = i % 7 + 1
      let week = i / 7
      if weekday == 1 { perfect = true }
      if let routine = plan.byDay[weekday],
        Double.random(in: 0..<1, using: &behavior) >= profile.skip
      {
        let roll = Double.random(in: 0..<1, using: &behavior)
        let total = routine.rows.count
        let boundary = Int(ceil(Double(total) * 0.6))
        let count =
          roll < 0.85
          ? total
          : roll < 0.95
            ? Int.random(in: boundary..<total, using: &behavior)
            : Int.random(in: 1..<boundary, using: &behavior)
        let full = count == total
        let pr =
          Double.random(in: 0..<1, using: &behavior) < (week < 4 ? 0.25 : week < 8 ? 0.15 : 0.10)
        let over = Double.random(in: 0..<1, using: &behavior) < 0.30
        attendance[day] = full ? .trained : .missed
        perfect = perfect && full
        streak = attendance[day]!.streak(after: streak)
        let start = day.addingTimeInterval(43200)
        var w = WorkoutSummary(
          start: start, end: start.addingTimeInterval(Double(count * 120 + (full ? 600 : 0))),
          timeZone: cal.timeZone)
        w.sets = Array(routine.rows.prefix(count))
        var at = 0
        var volume = 0.0
        var upper = 0.0
        for lift in routine.lifts {
          let key = routine.key + "/" + lift.move.id
          let kg = loads[key] ?? lift.kg
          for _ in 0..<lift.sets where at < count {
            var row = w.sets[at]
            row.weightKg = kg
            row.personalRecord = at == 0 && pr
            row.matchedPrevious = last[lift.move.id].map { kg >= $0.0 && row.reps >= $0.1 } ?? false
            if at > 0 || (over && count == 1) {
              row.restOffsetSeconds = over && at == count - 1 ? 45 : 0
            }
            if at > 0 { row.secondsSincePreviousLog = 120 }
            w.sets[at] = row
            let amount = kg * Double(row.reps)
            volume += amount
            if row.region == .upper { upper += amount }
            at += 1
          }
          if at >= count { break }
        }
        for row in w.sets { last[row.exerciseID] = (row.weightKg, row.reps) }
        var prior = history[routine.key, default: []].filter { i - $0.day <= 28 }
        if !prior.isEmpty {
          w.averageVolumeKg = prior.reduce(0) { $0 + $1.volume } / Double(prior.count)
          w.averageUpperVolumeKg = prior.reduce(0) { $0 + $1.upper } / Double(prior.count)
        }
        prior.append(.init(day: i, volume: volume, upper: upper))
        history[routine.key] = prior
        if full {
          var cardio = CardEngine.CardioSegment(minutes: 10)
          cardio.kind = .treadmill
          cardio.inclinePercent = 8
          w.cardio = [cardio]
        }
        w.completionFraction = Double(count) / Double(total)
        w.allPlannedSetsCompleted = full
        w.streakDays = streak
        w.plannedMinutes = Double(total * 2 + 10)
        w.lastPlannedWorkoutOfPerfectWeek = perfect && weekday == profile.weekdays.max()
        let shape = Shape(routine: routine.key, count: count, record: pr, overtime: over)
        for e in states.indices {
          let (deck, predicted) = try picker.pick(
            w, shape: shape, weekday: weekday, binder: states[e].binder)
          let score = ScoreEngine.score(w, deck: deck)
          guard abs(score.final - predicted) <= 1e-8 * max(1, score.final) else {
            throw NSError(domain: "Deck score cache disagrees with settlement", code: 1)
          }
          states[e].workouts += 1
          if score.contributions.contains(where: {
            $0.results.contains { $0.status == .fired && $0.stacks > 0 }
          }) {
            states[e].fired += 1
          }
          var s = states[e]
          let rewards = s.ledger.settle(
            id: ids[i], score: score, exit: full ? .finished : .abandoned, using: &s.rng)
          for r in rewards {
            if r.reason == .tier { s.ranks += 1 }
            try s.open(r.pack, catalog: catalog)
          }
          states[e] = s
        }
        if full {
          for lift in routine.lifts where lift.kg > 0 {
            let key = routine.key + "/" + lift.move.id
            let kg = loads[key] ?? lift.kg
            let next = try plan.next(lift, kg: kg)
            if next > kg {
              loads[key] = next
              break
            }
          }
        }
      } else {
        let disposition: Attendance = profile.weekdays.contains(weekday) ? .missed : .plannedRest
        attendance[day] = disposition
        streak = disposition.streak(after: streak)
        if disposition == .missed { perfect = false }
      }
      for e in states.indices {
        if monthEnds.contains(i),
          let r = states[e].ledger.monthReward(
            containing: day, asOf: day, calendar: cal, plannedDays: schedule, attendance: attendance
          )
        {
          try states[e].open(r.pack, catalog: catalog)
        }
        if weekday == 7 {
          let s = states[e]
          let two = catalog.cards.reduce(0) {
            $0 + ((s.binder.progress($1.id).star?.rawValue ?? 0) >= 2 ? 1 : 0)
          }
          cells[e][week].append(
            .init(
              packs: s.packs, cards: s.cards, owned: s.binder.uniqueOwned, two: two,
              three: s.binder.maxStarCards,
              fired: s.fired, workouts: s.workouts, ranks: s.ranks,
              score: s.ledger.weeklyPoints(at: day, calendar: cal)))
        }
      }
    }
  }
  return cells
}

func simulateV2(_ args: Arguments, calendar: Calendar, dates: [Date], output: URL) async throws {
  var lines = [
    "economy,profile,week,packs_mean,cards_mean,distinct_p50,star2_p50,star3_p50,score_p10,score_p50,score_p90,fired_share,rank_p50,rank_packs_mean"
  ]
  var combined = Array(
    repeating: Array(repeating: Array(repeating: [Sample](), count: args.weeks), count: 3), count: 3
  )
  try await withThrowingTaskGroup(of: (Int, [[[Sample]]]).self) { group in
    for (p, profile) in Profile.all.enumerated() {
      let strideSize = max(1, (args.users + 1) / 2)
      for start in stride(from: 0, to: args.users, by: strideSize) {
        let range = start..<min(start + strideSize, args.users)
        group.addTask { (p, try batch(args, profile, p, range, dates, calendar)) }
      }
    }
    for try await (p, cells) in group {
      for e in 0..<3 { for w in 0..<args.weeks { combined[e][p][w] += cells[e][w] } }
    }
  }
  for e in 0..<3 {
    for (p, profile) in Profile.all.enumerated() {
      for week in 0..<args.weeks {
        let a = combined[e][p][week]
        let n = a.count
        let mid = (n - 1) / 2
        func mean(_ k: KeyPath<Sample, Int>) -> String {
          fixed(Double(a.reduce(0) { $0 + $1[keyPath: k] }) / Double(n), 3)
        }
        let scores = a.map(\.score).sorted()
        let fired = a.reduce(0) { $0 + $1.fired }
        let workouts = a.reduce(0) { $0 + $1.workouts }
        let fields = [
          ["K0", "K1", "K1P"][e], profile.name, String(week + 1), mean(\.packs), mean(\.cards),
          String(a.map(\.owned).sorted()[mid]),
          String(a.map(\.two).sorted()[mid]), String(a.map(\.three).sorted()[mid]),
          fixed(scores[(n - 1) / 10], 3), fixed(scores[mid], 3),
          fixed(scores[n - 1 - n / 10], 3), fixed(Double(fired) / Double(max(1, workouts)), 6),
          String(args.ladder.current(points: scores[mid]).rawValue), mean(\.ranks),
        ]
        lines.append(fields.joined(separator: ","))
      }
    }
  }
  try (lines.joined(separator: "\n") + "\n").write(to: output, atomically: true, encoding: .utf8)
}
