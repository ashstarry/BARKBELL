import CardEngine
// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

// App CardStore.optimalIDs caches card and trait operands. The CLI also reuses identical
// workout shapes across users and switches from combinations to greedy additions above 20.
struct Shape: Hashable {
  let routine: String
  let count: Int
  let record, overtime: Bool
}
private struct Impact {
  let flat, add, times: Double
  static let zero = Impact(flat: 0, add: 0, times: 1)
  init(flat: Double, add: Double, times: Double) {
    self.flat = flat
    self.add = add
    self.times = times
  }
  init(_ effects: [EffectResult]) {
    var total = ScoreOperands(base: 0)
    total.apply(effects)
    self.init(flat: total.flat, add: total.add, times: total.times)
  }
}
private struct Lookup: Hashable {
  let slot: Int
  let base, volume, streak: Double
  let upper, perfect, weekday: Int
}
private final class ShapeTable {
  var fixed: [Impact?] = Array(repeating: nil, count: 192)
  var changing: [Lookup: Impact] = [:]
}
private struct Dependencies {
  var base = false, volume = false, upper = false, weekday = false, perfect = false, streak = false
  var fixed: Bool { !(base || volume || upper || weekday || perfect || streak) }
  init(_ effects: [Effect]) {
    func facts(_ c: Condition) -> [WorkoutFact] {
      var a: [WorkoutFact] = []
      if case .fact(let f) = c.metric { a.append(f) }
      return a + ((c.all ?? []) + (c.any ?? [])).flatMap(facts)
    }
    let f = Set(effects.flatMap { facts($0.condition) })
    base = effects.contains { $0.kind == .baseFraction }
    volume = f.contains(.volumeSteps)
    upper = f.contains(.upperAboveAverage)
    weekday = f.contains(.endWeekday)
    perfect = f.contains(.perfectWeekEnd)
    streak = f.contains(.streakDays)
  }
}
final class WorkoutDeckPicker {
  private let catalog: CardCatalog
  private var tables: [Shape: ShapeTable] = [:]
  private var decks: [Deck] = []
  private var dependencies: [Dependencies] = []
  private let traits: [Int]
  init(_ cat: CardCatalog) throws {
    catalog = cat
    traits = cat.cards.map { Trait.allCases.firstIndex(of: $0.trait)! }
    for c in cat.cards {
      for star in Star.allCases {
        decks.append(try Deck(snapshot: [(c.id, star)], catalog: cat))
        dependencies.append(Dependencies(c.effects(at: star)))
      }
    }
    for t in Trait.allCases {
      let members = cat.cards.filter { $0.trait == t }
      for n in 2...3 {
        decks.append(try Deck(snapshot: members.prefix(n).map { ($0.id, .one) }, catalog: cat))
        dependencies.append(Dependencies(ScoreEngine.bonus(t, n)))
      }
    }
  }
  func pick(_ w: WorkoutSummary, shape: Shape, weekday: Int, binder: CardCollection) throws -> (
    Deck, Double
  ) {
    let table: ShapeTable
    if let existing = tables[shape] {
      table = existing
    } else {
      table = ShapeTable()
      tables[shape] = table
    }
    let base = ScoreEngine.score(w, deck: try Deck(ids: [], collection: binder, catalog: catalog))
      .base
    let volume = w.measureFact(.volumeSteps) ?? -Double.infinity
    let upper = Int(w.measureFact(.upperAboveAverage) ?? -1)
    func impact(_ slot: Int) -> Impact {
      let d = dependencies[slot]
      if let cached = table.fixed[slot] { return cached }
      let key = Lookup(
        slot: slot, base: d.base ? base : 0, volume: d.volume ? volume : 0,
        streak: d.streak ? Double(w.streakDays) : 0,
        upper: d.upper ? upper : 0, perfect: d.perfect && w.lastPlannedWorkoutOfPerfectWeek ? 1 : 0,
        weekday: d.weekday ? weekday : 0)
      if !d.fixed, let cached = table.changing[key] { return cached }
      let score = ScoreEngine.score(w, deck: decks[slot])
      let value = Impact(
        slot < 180 ? score.contributions[0].results : score.activeTraits[0].results)
      if d.fixed { table.fixed[slot] = value } else { table.changing[key] = value }
      return value
    }
    var owned: [Int] = []
    var powers = Array(repeating: Impact.zero, count: 60)
    for (i, c) in catalog.cards.enumerated() {
      if let star = binder.progress(c.id).star {
        owned.append(i)
        powers[i] = impact(i * 3 + star.rawValue - 1)
      }
    }
    let bonds = (180..<192).map(impact)
    func value(_ a: Int, _ b: Int = -1, _ c: Int = -1) -> Double {
      let x = powers[a]
      let y = b < 0 ? .zero : powers[b]
      let z = c < 0 ? .zero : powers[c]
      let ta = traits[a]
      let tb = b < 0 ? -1 : traits[b]
      let tc = c < 0 ? -2 : traits[c]
      let bond: Impact
      if ta == tb {
        bond = bonds[ta * 2 + (ta == tc ? 1 : 0)]
      } else if ta == tc || tb == tc {
        bond = bonds[tc * 2]
      } else {
        bond = .zero
      }
      return ScoreEngine.final(
        base: base, flat: x.flat + y.flat + z.flat + bond.flat,
        add: x.add + y.add + z.add + bond.add, times: x.times * y.times * z.times * bond.times)
    }
    var ids = owned
    if (4...20).contains(owned.count) {
      var best = -Double.infinity
      for i in 0..<owned.count - 2 {
        for j in i + 1..<owned.count - 1 {
          for k in j + 1..<owned.count {
            let q = value(owned[i], owned[j], owned[k])
            if q > best {
              best = q
              ids = [owned[i], owned[j], owned[k]]
            }
          }
        }
      }
    } else if owned.count > 20 {
      var chosen: [Int] = []
      for _ in 0..<3 {
        var best = -Double.infinity
        var next = 0
        for id in owned where !chosen.contains(id) {
          let q: Double
          switch chosen.count {
          case 0: q = value(id)
          case 1: q = value(chosen[0], id)
          default: q = value(chosen[0], chosen[1], id)
          }
          if q > best {
            best = q
            next = id
          }
        }
        chosen.append(next)
      }
      ids = chosen
    }
    let deck = try Deck(ids: ids.map { catalog.cards[$0].id }, collection: binder, catalog: catalog)
    return (deck, value(ids[0], ids[1], ids[2]))
  }
}
