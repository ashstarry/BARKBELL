// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import Foundation

struct Economy {
    let name: String
    let drops: WorkoutPackSchedule
    let stars: StarThresholds

    static let current = Economy(name:"K0", drops:.standard, stars:.standard)
    static let all: [Economy] = {
        let finish = WorkoutPackSchedule(firstProgress:nil, secondProgress:nil)
        let twoDrops = WorkoutPackSchedule(firstProgress:nil, secondProgress:0.60)
        let ten = StarThresholds(two:4, three:10)
        return [current, .init(name:"K1", drops:finish, stars:.standard),
                .init(name:"K2", drops:twoDrops, stars:.standard), .init(name:"K3", drops:finish, stars:ten),
                .init(name:"K4", drops:twoDrops, stars:ten), .init(name:"K5", drops:finish, stars:.init(two:5,three:12))]
    }()
}

func compareEconomies(_ args: Arguments, base: Simulation, output: URL) async throws {
    var batches = [[String]](repeating: [], count: Economy.all.count)
    try await withThrowingTaskGroup(of: (Int,[String]).self) { group in
        for (index,economy) in Economy.all.enumerated() {
            group.addTask {
                var simulation = base
                return (index, try simulation.comparison(args, economy:economy))
            }
        }
        for try await (index,rows) in group { batches[index] = rows }
    }
    let header = "economy,profile,week,packs_mean,distinct_p10,distinct_p50,distinct_p90,star2_p50,star3_p50,wasted_mean,score_p50"
    let csv = ([header] + batches.flatMap { $0 }).joined(separator:"\n") + "\n"
    try csv.write(to: output, atomically:true, encoding:.utf8)
}
