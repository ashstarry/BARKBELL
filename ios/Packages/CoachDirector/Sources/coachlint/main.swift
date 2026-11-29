// SPDX-License-Identifier: AGPL-3.0-only
import CoachDirector
import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: coachlint <pack.json>\n".utf8))
    exit(2)
}
do {
    let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
    let pack = try LinePack.load(data)
    let findings = CoachLint.check(pack)
    for finding in findings { print(finding) }
    for cell in Coverage.cells(pack) where cell.count < cell.target {
        print("\(cell.coach).\(cell.tier).\(cell.scenario).\(cell.selector ?? "*")\tcoverage\t\(cell.count)/\(cell.target)")
    }
    print("\(pack.lines.count) lines, \(findings.count) lint findings")
    if !findings.isEmpty { exit(1) }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(2)
}
