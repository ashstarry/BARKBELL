// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import ImportKit
import OpenGymCore
import XCTest

/// Local-only: runs over real exports downloaded to a folder outside the repository (see handoff/IMPORT-001.REPORT.md).
/// Skipped when the folder is absent, so CI and other machines never need those files.
final class ImportRealSamplesTests: XCTestCase {
    static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BARKBELL_IMPORT_SAMPLES"]
        ?? "/path/to/import-samples")

    func testEveryDownloadedSampleParses() throws {
        let files = FileManager.default.enumerator(at: Self.folder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension.lowercased() == "csv" }
            .sorted { $0.path < $1.path } ?? []
        try XCTSkipIf(files.isEmpty, "No downloaded samples at \(Self.folder.path)")
        let importer = HistoryImporter(catalogue: try ExerciseCatalogue())
        let options = ImportOptions(assumedWeightUnit: .kg, timeZone: TimeZone(identifier: "UTC")!,
                                    now: Date(timeIntervalSince1970: 1_795_622_400))
        var totalSets = 0, matchedSets = 0, realSets = 0, realMatched = 0
        var unmatched: [String: Int] = [:]
        var rejected: [String] = []
        for file in files {
            let label = file.path.replacingOccurrences(of: Self.folder.path + "/", with: "")
            let data = try Data(contentsOf: file)
            let result: ImportResult
            let started = Date()
            do {
                result = try importer.parse(data, options: options)
            } catch let error as ImportError {
                // Only files that are not exports (or are empty) may be refused, and only for those reasons.
                switch error {
                case .unrecognizedHeader, .empty: rejected.append("\(label): \(error)")
                case .notText: XCTFail("\(label): not text")
                }
                continue
            }
            let s = result.summary
            let elapsed = Date().timeIntervalSince(started)
            let reasons = s.skippedByReason.map { "\($0.key.rawValue)=\($0.value)" }.sorted().joined(separator: ",")
            print(String(format: "SAMPLE %@ | %@/%@ | %d workouts, %d sets, %.1f%% sets matched, %d matched / %d unmatched names, skipped %d [%@], ignored %d, unit %@%@, %.0f ms",
                         label, result.format.source.rawValue, result.format.layout.rawValue, s.workouts, s.sets, s.setMatchRate * 100,
                         s.matched.count, s.unmatched.count, s.skipped.count, reasons, s.ignoredRows,
                         s.weightUnit.rawValue, s.weightUnitAssumed ? " (assumed)" : "", elapsed * 1000))
            XCTAssertEqual(result.workouts.reduce(0) { $0 + $1.setCount }, s.sets, label)
            totalSets += s.sets
            matchedSets += s.matched.reduce(0) { $0 + $1.sets }
            if !label.contains("exploratory") {
                realSets += s.sets
                realMatched += s.matched.reduce(0) { $0 + $1.sets }
                for name in s.unmatched { unmatched[name.name, default: 0] += name.sets }
            }
        }
        for line in rejected { print("REJECTED \(line)") }
        print(String(format: "MATCH RATE all files: %d/%d sets = %.1f%%; real exports only: %d/%d = %.1f%%",
                     matchedSets, totalSets, 100 * Double(matchedSets) / Double(max(1, totalSets)),
                     realMatched, realSets, 100 * Double(realMatched) / Double(max(1, realSets))))
        for (name, sets) in unmatched.sorted(by: { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }).prefix(40) {
            print("UNMATCHED \(sets) | \(name)")
        }
        XCTAssertGreaterThan(totalSets, 0)
    }
}
