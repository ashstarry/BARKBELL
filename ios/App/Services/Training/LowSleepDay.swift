// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation
import OpenGymCore
import CardEngine

func shouldEvaluate(minuteOfDay: Int, existing: SleepDecision?) -> Bool {
    guard minuteOfDay >= 240 else { return false }
    switch existing {
    case nil: return true
    case .noData: return minuteOfDay < 720
    case .ok, .low: return false
    }
}

/// Local-only sleep preferences and daily decisions. Raw HealthKit samples are never persisted.
@MainActor @Observable final class LowSleepDay {
    enum Choice: String, Codable { case restToday, trainLighter }
    enum Prompt: Equatable { case prompt(Int) }
    private struct Record: Codable { let assessment: SleepAssessment; var choice: Choice? }
    private var records: [String: Record]
    private(set) var sleepCheckEnabled: Bool
    private(set) var isReading = false
    private(set) var storageError: String?
    private var revision = 0
    private let defaults: UserDefaults
    private let historyURL: URL
    private let calendar: Calendar
    private let now: () -> Date
    private let reader = WatchSleepReader()

    init(defaults: UserDefaults = .standard, historyURL: URL? = nil, calendar: Calendar = .current, now: @escaping () -> Date = AppClock.now) {
        #if DEBUG
        let isolated = Self.galleryHistoryURL
        #else
        let isolated: URL? = nil
        #endif
        self.historyURL = historyURL ?? isolated ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DeviceSleep/days.json")
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        sleepCheckEnabled = isolated == nil && defaults.bool(forKey: "sleepCheckEnabled")
        records = (try? Data(contentsOf: self.historyURL)).flatMap { try? JSONDecoder().decode([String: Record].self, from: $0) } ?? [:]
    }

    private func key(_ date: Date) -> String {
        let d = calendar.dateComponents([.year,.month,.day], from: date)
        return "\(d.year!)-\(d.month!)-\(d.day!)"
    }

    var assessment: SleepAssessment? { records[key(now())]?.assessment }
    var prompt: Prompt? {
        guard sleepCheckEnabled, let row = records[key(now())], row.choice == nil, case .low(let minutes) = row.assessment.decision else { return nil }
        return .prompt(minutes)
    }

    func choice(on date: Date) -> Choice? { records[key(date)]?.choice }
    func shouldNudge(on date: Date) -> Bool { choice(on: date) != .restToday }

    func streak(previous: Int, on date: Date, attendance: Attendance) -> Int {
        choice(on: date) == .restToday ? previous : attendance.streak(after: previous)
    }

    /// Call only from the setting or from the accepted pre-prompt. Refresh never asks for authorization.
    func setEnabled(_ enabled: Bool) async throws {
        revision += 1
        let requested = revision
        if enabled { try await HealthAccess.request(defaults:defaults) }
        guard requested == revision else { return }
        sleepCheckEnabled = enabled
        defaults.set(enabled, forKey: "sleepCheckEnabled")
        if enabled { await refresh() }
    }

    func refresh() async {
        _ = await evaluate { date in try await self.reader.assessment(at: date, zone: self.calendar.timeZone) }
    }

    @discardableResult func evaluate(using read: (Date) async throws -> SleepAssessment) async -> Prompt? {
        let date = now(), revision = self.revision
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        guard sleepCheckEnabled, !isReading, shouldEvaluate(minuteOfDay: minute, existing: records[key(date)]?.assessment.decision) else { return nil }
        isReading = true
        defer { isReading = false }
        let result = (try? await read(date)) ?? SleepAssessment(minutes: 0, largestHeartRateGap: nil, decision: .noData)
        guard revision == self.revision, sleepCheckEnabled else { return nil }
        records[key(date)] = Record(assessment: result)
        persist()
        return prompt
    }

    @discardableResult func choose(_ choice: Choice) -> Bool {
        guard prompt != nil else { return false }
        records[key(now())]?.choice = choice
        persist()
        NotificationCenter.default.post(name:.sleepChoiceChanged,object:nil)
        return true
    }

    /// Settings → "Delete my data" (FIXLIST-001 item 3): forget every day's assessment and choice, switch the check
    /// off (memory and defaults) and remove the diary file, so nothing of the old sleep state lives on until the next
    /// launch. A read in flight is dropped (its revision no longer matches). Never asks Health for anything.
    func reset() {
        revision += 1
        records = [:]
        sleepCheckEnabled = false
        storageError = nil
        defaults.removeObject(forKey: "sleepCheckEnabled")
        if FileManager.default.fileExists(atPath: historyURL.path) { try? FileManager.default.removeItem(at: historyURL) }
    }

    func target(_ kg: Double, for exercise: ExerciseMovement, unit: MassUnit, day: Date) -> Double {
        LoadableWeight.kilograms(kg * (choice(on: day) == .trainLighter ? 0.75 : 1), for: exercise, unit: unit)
    }

    private func persist() {
        do {
            var folder = historyURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var resource = URLResourceValues()
            resource.isExcludedFromBackup = true
            try folder.setResourceValues(resource)
            try JSONEncoder().encode(records).write(to: historyURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            storageError = nil
        } catch {
            storageError = error.localizedDescription
        }
    }

    #if DEBUG
    // Initialize once per fixture process. Never remove the user's own sleep history.
    static let galleryHistoryURL: URL? = {
        guard ProcessInfo.processInfo.isFreshGalleryFixture else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("BarkbellGallery/DeviceSleep/days.json")
        do { try resetGalleryDiary(at:url) }
        catch { preconditionFailure("Could not reset the fixture diary: \(error)") }
        return url
    }()

    static func resetGalleryDiary(at url: URL) throws {
        if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) }
    }

    #endif

    /// Screenshot fixtures only. `Features/Body/BodyFixtures.swift` calls it outside `#if DEBUG`, so it must exist in
    /// Release too, where it does nothing.
    func force(_ decision: SleepDecision) {
        #if DEBUG || BARKBELL_ADMIN
        revision += 1
        sleepCheckEnabled = true
        let minutes: Int
        switch decision { case .low(let n), .ok(let n): minutes = n; case .noData: minutes = 0 }
        records[key(now())] = Record(assessment: .init(minutes: minutes, largestHeartRateGap: minutes > 0 ? 300 : nil, decision: decision))
        persist()
        #endif
    }
}
