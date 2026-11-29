// SPDX-License-Identifier: AGPL-3.0-only
// Row handling adapted from openGym frontend/src/lib/import-csv.js (parseWorkoutRows) at e4a68a94.
// Deliberate deviations: loads convert with BARKBELL's own exact rule (OpenGymCore `Mass`, no 0.01 kg rounding);
// a file without times keeps one workout per date and title; failure sets stay completed sets (see the writer).
import Foundation
import OpenGymCore

/// Caller choices for one parse.
public struct ImportOptions: Sendable {
    /// Unit assumed when the file does not state one (Strong's older export). Pass the profile's unit.
    public var assumedWeightUnit: MassUnit
    /// Time zone the file's wall-clock times are read in (the exporting apps write local time).
    public var timeZone: TimeZone
    /// "Now", for rejecting dates in the future.
    public var now: Date

    public init(assumedWeightUnit: MassUnit = .kg, timeZone: TimeZone = .current, now: Date = Date()) {
        self.assumedWeightUnit = assumedWeightUnit
        self.timeZone = timeZone
        self.now = now
    }
}

/// Reads Strong and Hevy CSV exports into a neutral `ImportResult`, without touching any store.
public struct HistoryImporter: Sendable {
    /// Loads beyond these are broken cells, not records.
    static let maxKg = 2000.0, maxReps = 1000.0, maxMetres = 1_000_000.0, maxSeconds = 86_400.0
    public let matcher: ExerciseMatcher

    /// Uses the shipped catalogue and alias table.
    public init(catalogue: ExerciseCatalogue) { matcher = ExerciseMatcher(catalogue: catalogue) }

    /// Decodes UTF-8 (with or without BOM) or UTF-16 bytes.
    public static func text(from data: Data) throws -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let s = String(data: data, encoding: .utf16) { return s }
        if let s = String(data: data, encoding: .utf8) { return s }
        throw ImportError.notText
    }

    /// Recognises the file from its header only (for a quick "this is a Strong file" answer).
    public func detect(_ text: String, assumedWeightUnit: MassUnit = .kg) throws -> ImportFormat {
        let separator = CSVReader.separator(of: text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text)
        guard let header = CSVReader.records(text, separator: separator).first else { throw ImportError.empty }
        return try ImportDetector.detect(header: header.cells, separator: separator, assumedWeightUnit: assumedWeightUnit)
    }

    /// Parses raw file bytes.
    public func parse(_ data: Data, options: ImportOptions = ImportOptions()) throws -> ImportResult {
        try parse(text: Self.text(from: data), options: options)
    }

    /// Parses a whole export. Never fails on a bad row: such rows are listed in `summary.skipped`.
    /// - Throws: `ImportError.empty` (no data rows) or `.unrecognizedHeader` (not a Strong or Hevy export).
    public func parse(text: String, options: ImportOptions = ImportOptions()) throws -> ImportResult {
        let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let separator = CSVReader.separator(of: body)
        let records = CSVReader.records(body, separator: separator)
        guard let header = records.first else { throw ImportError.empty }
        let format = try ImportDetector.detect(header: header.cells, separator: separator,
                                               assumedWeightUnit: options.assumedWeightUnit)
        guard records.count > 1 else { throw ImportError.empty }
        let map = mapHeader(header.cells, hevy: format.source == .hevy)
        var builder = Builder(format: format, map: map, matcher: matcher, options: options)
        for record in records.dropFirst() { builder.read(record) }
        return builder.finish()
    }
}

/// Accumulates rows into workouts.
private struct Builder {
    let format: ImportFormat
    let map: HeaderMap
    let matcher: ExerciseMatcher
    let options: ImportOptions
    let calendar: Calendar

    struct ExerciseDraft { var name: String; var superset: String?; var notes: [String] = []; var sets: [ImportedSet] = [] }
    struct WorkoutDraft {
        var start: Date; var end: Date?; var title: String; var notes = ""
        var order: [String] = []; var exercises: [String: ExerciseDraft] = [:]
        var pendingNotes: [(String, String)] = []
    }
    var workouts: [String: WorkoutDraft] = [:]
    var workoutOrder: [String] = []
    var skipped: [SkippedRow] = []
    var ignored = 0
    var matches: [String: ExerciseMatch] = [:]

    init(format: ImportFormat, map: HeaderMap, matcher: ExerciseMatcher, options: ImportOptions) {
        self.format = format; self.map = map; self.matcher = matcher; self.options = options
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = options.timeZone
        self.calendar = calendar
    }

    func cell(_ r: CSVRecord, _ f: ImportField) -> String {
        guard let i = map[f], i < r.cells.count else { return "" }
        return r.cells[i].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Hevy writes a line break inside a note as the two characters `\n`.
    func note(_ s: String) -> String {
        format.source == .hevy ? s.replacingOccurrences(of: "\\r\\n", with: "\n").replacingOccurrences(of: "\\n", with: "\n") : s
    }

    mutating func skip(_ r: CSVRecord, _ reason: SkipReason, _ detail: String) {
        skipped.append(SkippedRow(line: r.line, reason: reason, detail: String(detail.prefix(60))))
    }

    mutating func read(_ r: CSVRecord) {
        let name = cell(r, .exercise).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let order = cell(r, .setOrder)
        let lowerOrder = order.lowercased()
        if lowerOrder == "rest timer" || lowerOrder == "temporizador de descanso" { ignored += 1; return }
        guard !name.isEmpty else { return skip(r, .missingExercise, r.cells.joined(separator: String(format.separator))) }
        let dateCell = cell(r, format.source == .hevy ? .startTime : .date)
        let start: Date
        switch instant(parseWhen(dateCell), calendar: calendar, now: options.now) {
        case .bad: return skip(r, .badDate, dateCell)
        case .future: return skip(r, .futureDate, dateCell)
        case .date(let d, _): start = d
        }
        let title = cell(r, .workoutName)
        let workoutKey = "\(start.timeIntervalSince1970)|\(title)"
        if workouts[workoutKey] == nil {
            workouts[workoutKey] = WorkoutDraft(start: start, end: end(r, start: start), title: title)
            workoutOrder.append(workoutKey)
        }
        let workoutNote = note(cell(r, .workoutNotes))
        if workouts[workoutKey]!.notes.isEmpty, !workoutNote.isEmpty { workouts[workoutKey]!.notes = workoutNote }
        // Strong's note on an exercise for that workout is a row of its own.
        if lowerOrder == "note" || lowerOrder == "nota" {
            let text = cell(r, .notes)
            if !text.isEmpty { workouts[workoutKey]!.pendingNotes.append((name, text)) }
            ignored += 1
            return
        }
        guard let set = measuredSet(r, order: lowerOrder) else { return }
        if matches[name] == nil { matches[name] = matcher.match(name) }
        var w = workouts[workoutKey]!
        if w.exercises[name] == nil {
            w.exercises[name] = ExerciseDraft(name: name)
            w.order.append(name)
        }
        let superset = cell(r, .superset)
        if !superset.isEmpty, w.exercises[name]!.superset == nil { w.exercises[name]!.superset = superset }
        let exerciseNote = format.source == .hevy ? note(cell(r, .notes)) : ""
        if !exerciseNote.isEmpty, !w.exercises[name]!.notes.contains(exerciseNote) { w.exercises[name]!.notes.append(exerciseNote) }
        w.exercises[name]!.sets.append(set)
        workouts[workoutKey] = w
    }

    func end(_ r: CSVRecord, start: Date) -> Date? {
        if format.source == .hevy {
            guard case .date(let e, _) = instant(parseWhen(cell(r, .endTime)), calendar: calendar, now: options.now.addingTimeInterval(86_400))
            else { return nil }
            return e > start ? e : nil
        }
        var seconds: Int?
        if map.has(.durationSeconds), case .value(let s) = number(cell(r, .durationSeconds)) { seconds = Int(s.rounded()) }
        else if map.has(.duration) { seconds = durationSeconds(cell(r, .duration)) }
        guard let s = seconds, s > 0, Double(s) <= HistoryImporter.maxSeconds else { return nil }
        return start.addingTimeInterval(Double(s))
    }

    mutating func measuredSet(_ r: CSVRecord, order: String) -> ImportedSet? {
        // Load, in the row's own unit.
        var load: Double?, unit = format.weightUnit
        func read(_ f: ImportField) -> CellNumber { number(cell(r, f)) }
        let kgCell = map.has(.weightKg) ? read(.weightKg) : .empty
        let lbCell = map.has(.weightLb) ? read(.weightLb) : .empty
        let plain = map.has(.weight) ? read(.weight) : .empty
        for (value, u) in [(kgCell, MassUnit.kg), (lbCell, .lb)] {
            if case .bad = value { skip(r, .badNumber, cell(r, u == .kg ? .weightKg : .weightLb)); return nil }
        }
        if case .value(let k) = kgCell, k != 0 || lbCell == .empty { load = k; unit = .kg }
        else if case .value(let p) = lbCell { load = p; unit = .lb }
        else if case .value(let k) = kgCell { load = k; unit = .kg }
        else if case .value(let v) = plain {
            load = v
            let u = cell(r, .weightUnit).lowercased()
            unit = u.hasPrefix("lb") ? .lb : u.hasPrefix("kg") ? .kg : format.weightUnit
        } else if case .bad = plain { skip(r, .badNumber, cell(r, .weight)); return nil }
        var reps: Double?, seconds: Double?, distance: Double?, metresFactor = format.metresPerDistanceUnit
        switch read(.reps) { case .bad: skip(r, .badNumber, cell(r, .reps)); return nil; case .value(let v): reps = v; case .empty: break }
        switch read(.seconds) { case .bad: skip(r, .badNumber, cell(r, .seconds)); return nil; case .value(let v): seconds = v; case .empty: break }
        let distanceField: ImportField? = [.distanceMetres, .distanceKm, .distanceMiles, .distance].first { map.has($0) }
        if format.source == .hevy {
            metresFactor = format.metresPerDistanceUnit
        } else if let f = distanceField {
            metresFactor = f == .distanceMetres ? 1 : f == .distanceKm ? 1000 : f == .distanceMiles ? 1609.344 : format.metresPerDistanceUnit
            let u = cell(r, .distanceUnit).lowercased()
            if f == .distance, !u.isEmpty { metresFactor = ["m": 1, "km": 1000, "mi": 1609.344, "miles": 1609.344, "yd": 0.9144, "ft": 0.3048][u] ?? metresFactor }
        }
        let distanceCell: ImportField? = format.source == .hevy
            ? (map.has(.distanceKm) && format.metresPerDistanceUnit == 1000 ? .distanceKm : map.has(.distanceMiles) ? .distanceMiles : nil)
            : distanceField
        if let f = distanceCell {
            switch read(f) { case .bad: skip(r, .badNumber, cell(r, f)); return nil; case .value(let v): distance = v * metresFactor; case .empty: break }
        }
        let kgValue = load.map { Mass($0, unit: unit).kilograms }
        for (value, limit) in [(kgValue, HistoryImporter.maxKg), (reps, HistoryImporter.maxReps),
                               (seconds, HistoryImporter.maxSeconds), (distance, HistoryImporter.maxMetres)] {
            if let v = value, v < 0 || v > limit { skip(r, .outOfRange, String(v)); return nil }
        }
        let repCount = reps.map { Int($0.rounded()) }
        let secondCount = seconds.map { Int($0.rounded()) }
        // A load alone (no reps, time or distance) is not a set: a truncated row or an empty planned set.
        guard (repCount ?? 0) > 0 || (secondCount ?? 0) > 0 || (distance ?? 0) > 0 else {
            skip(r, .nothingMeasured, cell(r, .exercise)); return nil
        }
        let typeCell = cell(r, .setType).lowercased()
        let kind: ImportSetKind
        if order == "w" || typeCell.contains("warm") || typeCell.contains("calent") { kind = .warmup }
        else if order == "d" || typeCell.contains("drop") || typeCell.contains("descend") { kind = .drop }
        else if order == "f" || typeCell == "failure" || typeCell == "f" || typeCell.contains("fallo") { kind = .failure }
        else { kind = .normal }
        let setNote = format.source == .strong ? cell(r, .notes) : ""
        return ImportedSet(kind: kind, weightKg: kgValue.flatMap { $0 > 0 ? $0 : nil }, reps: repCount.flatMap { $0 > 0 ? $0 : nil },
                           seconds: secondCount.flatMap { $0 > 0 ? $0 : nil }, metres: distance.flatMap { $0 > 0 ? $0 : nil },
                           rpe: effort(cell(r, .rpe)), note: setNote.isEmpty ? nil : setNote, line: r.line)
    }

    mutating func finish() -> ImportResult {
        var result: [ImportedWorkout] = []
        var counts: [String: (sets: Int, workouts: Int)] = [:]
        for key in workoutOrder {
            guard var w = workouts[key] else { continue }
            for (name, text) in w.pendingNotes where w.exercises[name] != nil {
                if !w.exercises[name]!.notes.contains(text) { w.exercises[name]!.notes.insert(text, at: 0) }
            }
            var exercises = w.order.compactMap { name -> ImportedExercise? in
                guard let e = w.exercises[name], !e.sets.isEmpty else { return nil }
                var notes = e.notes
                for text in e.sets.compactMap(\.note) where !notes.contains(text) { notes.append(text) }
                return ImportedExercise(name: e.name, match: matches[name] ?? ExerciseMatch(catalogueID: nil, kind: .unmatched, score: 0),
                                        supersetGroup: e.superset, notes: notes, sets: e.sets)
            }
            guard !exercises.isEmpty else { continue }
            // A superset needs at least two exercises.
            let groups = Dictionary(grouping: exercises.compactMap(\.supersetGroup), by: { $0 })
            for i in exercises.indices where (groups[exercises[i].supersetGroup ?? ""]?.count ?? 0) < 2 { exercises[i].supersetGroup = nil }
            for e in exercises {
                counts[e.name, default: (0, 0)].sets += e.sets.count
                counts[e.name, default: (0, 0)].workouts += 1
            }
            result.append(ImportedWorkout(start: w.start, end: w.end, title: w.title, notes: w.notes, exercises: exercises))
        }
        result.sort { $0.start == $1.start ? $0.title < $1.title : $0.start < $1.start }
        let names = counts.map { ImportNameCount(name: $0.key, match: matches[$0.key]!, sets: $0.value.sets, workouts: $0.value.workouts) }
            .sorted { $0.sets == $1.sets ? $0.name < $1.name : $0.sets > $1.sets }
        let matched = names.filter { $0.match.catalogueID != nil }
        let total = names.reduce(0) { $0 + $1.sets }
        let summary = ImportSummary(
            workouts: result.count, sets: total, firstWorkout: result.first?.start, lastWorkout: result.last?.start,
            matched: matched, unmatched: names.filter { $0.match.catalogueID == nil },
            skipped: skipped, skippedByReason: Dictionary(grouping: skipped, by: \.reason).mapValues(\.count),
            ignoredRows: ignored, weightUnit: format.weightUnit, weightUnitAssumed: format.weightUnitAssumed,
            setMatchRate: total == 0 ? 0 : Double(matched.reduce(0) { $0 + $1.sets }) / Double(total))
        return ImportResult(format: format, workouts: result, summary: summary)
    }
}
