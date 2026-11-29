// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CardEngine

enum ArgumentsError: Error, CustomStringConvertible {
    case usage
    var description: String { "cardsim --seed <unsigned integer> --users <positive integer> [--v2 [--ladder v1|v2]] [--weeks <positive integer>] [--out <csv> [--odds <csv>]] [--economies <csv>]" }
}

struct Arguments {
    let seed: UInt64
    let users: Int
    let weeks: Int
    let economies: URL?
    let out: URL?
    let odds: URL?
    let ladder: WeeklyRankLadder
    let v2: Bool
    init(_ input: [String]) throws {
        v2 = input.contains("--v2")
        let args = input.filter { $0 != "--v2" }
        var values: [String:String] = [:]
        guard args.count.isMultiple(of:2) else { throw ArgumentsError.usage }
        for i in stride(from:0,to:args.count,by:2) {
            guard ["--seed","--users","--out","--odds","--weeks","--economies","--ladder"].contains(args[i]), values[args[i]] == nil else { throw ArgumentsError.usage }
            values[args[i]] = args[i+1]
        }
        guard let seed = values["--seed"].flatMap(UInt64.init), let users = values["--users"].flatMap(Int.init),
              users > 0, let weeks = Int(values["--weeks"] ?? "12"), (1...Int.max/7).contains(weeks)
        else { throw ArgumentsError.usage }
        guard let ladder = WeeklyRankLadder(rawValue:values["--ladder"] ?? (v2 ? "v2":"v1")),
              v2 || values["--ladder"] == nil else { throw ArgumentsError.usage }
        self.ladder = ladder
        self.seed = seed
        self.users = users
        self.weeks = weeks
        func path(_ name: String) -> URL? { values[name].map { URL(fileURLWithPath: $0).standardizedFileURL } }
        out = path("--out")
        odds = path("--odds")
        economies = path("--economies")
        let paths = [out, odds, economies].compactMap { $0 }
        guard !v2 || (out != nil && odds == nil && economies == nil), out != nil || economies != nil, odds == nil || out != nil,
              paths.count == Set(paths).count, !values.values.contains("") else { throw ArgumentsError.usage }
    }
}

struct Profile {
    let name: String, weekdays: Set<Int>, skip: Double, wish: Rarity?
    static let all = [
        Profile(name:"casual",weekdays:[1,3,5],skip:0.20,wish:nil),
        Profile(name:"regular",weekdays:[1,2,4,5],skip:0.10,wish:.epic),
        Profile(name:"keen",weekdays:[1,2,3,4,5],skip:0.05,wish:.legendary)
    ]
}

struct SlotOdds {
    var counts = [Int](repeating:0,count:4)
    var total = 0, foils = 0
    mutating func record(_ rarity: Rarity, foil: Bool) {
        counts[Rarity.allCases.firstIndex(of:rarity)!] += 1
        total += 1
        if foil { foils += 1 }
    }
}

struct Week {
    var standards = 0, golds = 0, star2 = 0, star3 = 0, duplicates = 0
    var score = 0.0
    var distinct: [Int] = []
    var allPacks = 0, wasted = 0
    var twoStars: [Int] = [], threeStars: [Int] = [], weeklyScores: [Double] = []

    func economyCSV(economy: String, profile: String, week: Int) -> String {
        let owned = distinct.sorted()
        let n = owned.count
        let median = (n-1)/2
        let fields = [economy, profile, String(week), fixed(Double(allPacks)/Double(n),3),
                      String(owned[(n-1)/10]), String(owned[median]), String(owned[n-1-n/10]),
                      String(twoStars.sorted()[median]), String(threeStars.sorted()[median]),
                      fixed(Double(wasted)/Double(n),3), fixed(weeklyScores.sorted()[median],3)]
        return fields.joined(separator:",")
    }

    func csv(profile: String, week: Int) -> String {
        let sorted = distinct.sorted(), n = sorted.count
        func mean(_ total: Int) -> String { fixed(Double(total)/Double(n),3) }
        func percentile(_ p: Double) -> Int { sorted[Int(ceil(p*Double(n)))-1] }
        return [profile,String(week),mean(standards),mean(golds),mean(sorted.reduce(0,+)),
                String(percentile(0.1)),String(percentile(0.9)),mean(star2),mean(star3),
                mean(duplicates),fixed(score/Double(n),3)].joined(separator:",")
    }
}

func fixed(_ value: Double, _ digits: Int) -> String {
    String(format:"%.*f",locale:Locale(identifier:"en_US_POSIX"),digits,value)
}

struct Simulation {
    let catalog: CardCatalog, opener: PackOpener, calendar: Calendar
    let priority: [Card], days: [Date], monthEnds: Set<Int>
    let upper: [WorkoutSet], lower: [WorkoutSet]
    let sessionIDs: [UUID]
    var rng: SeededCardGenerator
    private var behaviorRNG: SeededCardGenerator?
    var economy = Economy.current
    var odds = [SlotOdds](repeating:SlotOdds(),count:9)

    init(seed: UInt64, weeks: Int) throws {
        let catalog = try CardCatalog()
        self.catalog = catalog; opener = PackOpener(catalog:catalog); rng = SeededCardGenerator(seed:seed)
        // The stable tie ordering is independent of dictionary and process hash seeds.
        priority = catalog.cards.sorted {
            let ranks = Rarity.allCases
            if $0.rarity != $1.rarity { return ranks.firstIndex(of:$0.rarity)! > ranks.firstIndex(of:$1.rarity)! }
            return $0.id < $1.id
        }
        var cal = Calendar(identifier:.gregorian); cal.timeZone = TimeZone(secondsFromGMT:0)!
        calendar = cal
        let monday = cal.date(from:DateComponents(year:2024,month:1,day:1))!
        let dates = (0..<weeks*7).map { cal.date(byAdding:.day,value:$0,to:monday)! }
        days = dates
        sessionIDs = dates.indices.map { day in
            let n = UInt64(day)
            return UUID(uuid: (0,0,0,0,0,0,0,0,UInt8(truncatingIfNeeded:n>>56),UInt8(truncatingIfNeeded:n>>48),
                               UInt8(truncatingIfNeeded:n>>40),UInt8(truncatingIfNeeded:n>>32),UInt8(truncatingIfNeeded:n>>24),
                               UInt8(truncatingIfNeeded:n>>16),UInt8(truncatingIfNeeded:n>>8),UInt8(truncatingIfNeeded:n)))
        }
        monthEnds = Set(dates.indices.filter { i in
            cal.component(.month,from:dates[i]) != cal.component(.month,from:cal.date(byAdding:.day,value:1,to:dates[i])!)
        })
        func sets(_ region: Region) -> [WorkoutSet] {
            (0..<18).map { i in
                var row = WorkoutSet(exerciseID:"\(region.rawValue)-\(i/3)")
                row.region = region; row.reps = 8; row.metPlannedTarget = true
                if i > 0 { row.secondsSincePreviousLog = 90; row.restOffsetSeconds = 0 }
                return row
            }
        }
        upper = sets(.upper); lower = sets(.lower)
    }

    func best(_ binder: CardCollection) throws -> Deck {
        var tiers = [[String]](repeating:[],count:3)
        for card in priority {
            if let star = binder.progress(card.id).star, tiers[star.rawValue-1].count < 3 {
                tiers[star.rawValue-1].append(card.id)
            }
            if tiers[2].count == 3 { break }
        }
        return try Deck(ids:Array(tiers.reversed().joined().prefix(3)),collection:binder,catalog:catalog)
    }
    mutating func measure(_ copies:[CardCopy], type:PackType) {
        let base = PackType.allCases.firstIndex(of:type)!*3
        for (i,c) in copies.enumerated() { odds[base+i].record(catalog[c.id]!.rarity,foil:c.foil) }
    }

    // Paired comparisons keep attendance and PR draws independent of the number of packs opened.
    // The original pacing command continues to use its single historical stream.
    private mutating func event(probability: Double) -> Bool {
        if var generator = behaviorRNG {
            let outcome = Double.random(in: 0..<1, using: &generator) < probability
            behaviorRNG = generator
            return outcome
        }
        return Double.random(in: 0..<1, using: &rng) < probability
    }

    mutating func user(_ profile: Profile, weeks: inout [Week]) throws {
        var binder = CardCollection(starThresholds: economy.stars)
        var ledger = RewardLedger(simulationSchedule: economy.drops, ladder:.v1)
        guard let gift = try opener.starter(focus:[],collection:&binder,using:&rng) else { throw CardError.invalidCatalogue }
        var standards = gift.packs.count, golds = 0, copies = gift.packs.joined().count, streak = 0
        for starter in gift.packs { measure(starter,type:.standard) }
        if let wish = profile.wish {
            binder.wish(for:catalog.cards.first { $0.rarity == wish && binder.progress($0.id).star == nil })
        }
        var equipped = try best(binder), attendance: [Date:Attendance] = [:]
        let planned = days.enumerated().filter { profile.weekdays.contains($0.offset%7+1) }.map(\.element)
        var workouts = 0, missed = false
        var packsOpened = gift.packs.count
        for (i,day) in days.enumerated() {
            let week = i/7, weekday = i%7+1
            if weekday == 1 { workouts = 0; missed = false }
            var rewards: [EarnedPack] = []
            let disposition: Attendance
            if !profile.weekdays.contains(weekday) { disposition = .plannedRest }
            else if event(probability:profile.skip) { disposition = .missed; missed = true }
            else { disposition = .trained }
            attendance[day] = disposition; streak = disposition.streak(after:streak)
            if disposition == .trained {
                workouts += 1
                let start = day.addingTimeInterval(12*3600)
                var w = WorkoutSummary(start:start,end:start.addingTimeInterval(54*60),timeZone:calendar.timeZone)
                w.sets = workouts == 1 || workouts == 3 ? lower : upper
                w.sets[0].personalRecord = event(probability: week < 4 ? 0.25 : week < 8 ? 0.15 : 0.10)
                w.cardio = [CardioSegment(minutes:10)]; w.completionFraction = 1; w.allPlannedSetsCompleted = true
                w.streakDays = streak; w.lastPlannedWorkoutOfPerfectWeek = !missed && weekday == profile.weekdays.max()
                let score = ScoreEngine.score(w,deck:equipped)
                let id = sessionIDs[i]
                rewards = ledger.settle(id:id,score:score,exit:.finished,using:&rng)
            }
            if monthEnds.contains(i), let pack = ledger.monthReward(containing:day,asOf:day,calendar:calendar,plannedDays:planned,attendance:attendance) {
                rewards.append(pack)
            }
            for reward in rewards {
                let pack = reward.pack, measureOdds = binder.wishID == nil
                let seal = opener.seal(pack,using:&rng)
                let drawn = try opener.openSealed(seal,type:pack.type,collection:&binder)
                if measureOdds { measure(drawn,type:pack.type) }
                if pack.type == .standard { standards += 1 }
                if pack.type == .gold { golds += 1 }
                copies += drawn.count
                packsOpened += 1
            }
            if disposition == .trained || !rewards.isEmpty { equipped = try best(binder) }
            if weekday == 7 {
                let owned = binder.uniqueOwned, points = ledger.weeklyPoints(at:day,calendar:calendar)
                // Weekly rank rewards already came from the ledger's rank transition at settlement.
                weeks[week].standards += standards; weeks[week].golds += golds
                weeks[week].distinct.append(owned); weeks[week].duplicates += copies-owned
                let two = catalog.cards.reduce(0) { $0 + ((binder.progress($1.id).star?.rawValue ?? 0) >= 2 ? 1 : 0) }
                let three = binder.maxStarCards
                weeks[week].star2 += two
                weeks[week].star3 += three
                weeks[week].score += points
                if behaviorRNG != nil {
                    weeks[week].allPacks += packsOpened
                    weeks[week].wasted += copies - binder.binderCopies
                    weeks[week].twoStars.append(two)
                    weeks[week].threeStars.append(three)
                    weeks[week].weeklyScores.append(points)
                }
            }
        }
    }

    mutating func comparison(_ args: Arguments, economy: Economy) throws -> [String] {
        self.economy = economy
        var users = SeededCardGenerator(seed: args.seed)
        var rows: [String] = []
        for profile in Profile.all {
            var weeks = [Week](repeating: Week(), count: args.weeks)
            for _ in 0..<args.users {
                behaviorRNG = SeededCardGenerator(seed: users.next())
                rng = SeededCardGenerator(seed: users.next())
                try user(profile, weeks: &weeks)
            }
            rows += weeks.enumerated().map { $0.element.economyCSV(economy: economy.name, profile: profile.name, week: $0.offset+1) }
        }
        return rows
    }

    mutating func run(_ args: Arguments, output: URL) throws {
        var lines = ["profile,week,packs_standard_mean,packs_gold_mean,distinct_mean,distinct_p10,distinct_p90,star2_mean,star3_mean,duplicates_mean,score_mean"]
        for profile in Profile.all {
            var weeks = [Week](repeating:Week(),count:args.weeks)
            for _ in 0..<args.users { try user(profile,weeks:&weeks) }
            lines += weeks.enumerated().map { $0.element.csv(profile:profile.name,week:$0.offset+1) }
        }
        try (lines.joined(separator:"\n")+"\n").write(to:output,atomically:true,encoding:.utf8)
        if let path = args.odds {
            var rows = ["pack,slot,common,rare,epic,legendary,foil"]
            for (t,type) in PackType.allCases.enumerated() {
                for i in 0..<3 {
                    let o = odds[t*3+i]
                    let values = (o.counts+[o.foils]).map { fixed(o.total == 0 ? 0 : Double($0)/Double(o.total),4) }
                    rows.append(([type == .advanced ? "premium" : type.rawValue,String(i+1)]+values).joined(separator:","))
                }
            }
            try (rows.joined(separator:"\n")+"\n").write(to:path,atomically:true,encoding:.utf8)
        }
    }
}

do {
    let args = try Arguments(Array(CommandLine.arguments.dropFirst()))
    var simulation = try Simulation(seed: args.seed, weeks: args.weeks)
    if let output = args.out {
        if args.v2 { try await simulateV2(args, calendar: simulation.calendar, dates: simulation.days, output: output) }
        else { try simulation.run(args, output: output) }
    }
    if let output = args.economies { try await compareEconomies(args, base: simulation, output: output) }
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1)
}
