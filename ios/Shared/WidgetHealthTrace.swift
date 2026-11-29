// SPDX-License-Identifier: AGPL-3.0-only
import ActivityKit
import Darwin
import Foundation

/// Device report 2026-11-28: iOS killed the widget extension for going over its memory limit (about 30 MB on an
/// iPhone 15 Pro) while it drew the workout card, so the card's keys looked dead and later the card never appeared.
/// Two small traces in the App Group make that visible on the phone (Admin › 7 Outside the app):
/// - the extension notes its own memory each time it draws the workout card (`noteMemory`, a file in the group);
/// - the app notes every state the workout's Live Activity goes through, with the time (`follow`).
/// A card that vanished with "dismissed" moments after "active", and a memory line near the limit, is the extension
/// being killed. Nothing about the workout itself is written.
enum WidgetHealthTrace {
    static let activityKey = "lock.activityTrace"
    private static var store: UserDefaults? { UserDefaults(suiteName: BuildIdentity.appGroup) }

    // MARK: The extension's memory

    /// This process's physical footprint and its lifetime peak, in bytes (the numbers jetsam's limit is checked
    /// against).
    static func footprint() -> (now: UInt64, peak: UInt64)? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return (info.phys_footprint, UInt64(max(0, info.ledger_phys_footprint_peak)))
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var lastNote = Date.distantPast

    /// The extension's notes: a small text file in the App Group container, one line per note.
    ///
    /// Device report 2026-11-28: on the phone the admin panel said "not drawn since install" although the card had
    /// been drawn and used, while the app's own lines (written to the App Group's defaults) did show; on the
    /// simulator the extension's defaults write does arrive. Likely cause (not proven on a phone): the extension is
    /// suspended the moment it hands its drawing over, and a defaults write reaches the shared store only later,
    /// through the preferences daemon; the app may also keep an older cached copy of the suite. A file written
    /// atomically is on disk when the call returns and is read fresh by the app (the container the coach widget's
    /// snapshot already uses on the phone).
    static let memoryFileName = "widget-memory-trace.txt"
    private static var memoryURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: BuildIdentity.appGroup)?
            .appendingPathComponent(memoryFileName)
    }

    /// Called by the extension as it builds the workout card. At most one line a second; the last
    /// eight are kept. A line is written even when the memory cannot be read, so the phone tells "never called"
    /// (no line) from "the kernel refused" ("memory unreadable").
    static func noteMemory(_ surface: String, at date: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        guard date.timeIntervalSince(lastNote) >= 1, let url = memoryURL else { return }
        lastNote = date
        let line = "\(LockKeyTrace.stamp(date)) \(surface) " + (footprint().map {
            String(format: "%.1f MB, peak %.1f MB", Double($0.now) / 1_048_576, Double($0.peak) / 1_048_576)
        } ?? "memory unreadable")
        let lines = Array((readLines(url) + [line]).suffix(8))
        try? Data(lines.joined(separator: "\n").utf8).write(to: url, options: .atomic)
    }

    private static func readLines(_ url: URL) -> [String] {
        (try? String(contentsOf: url, encoding: .utf8)).map { $0.split(separator: "\n").map(String.init) } ?? []
    }

    /// Oldest first.
    static var memoryLines: [String] { memoryURL.map(readLines) ?? [] }

    // MARK: The activity's states (app side)

    @MainActor private static var following: Set<String> = []

    /// Notes `activity`'s states as they change (active, stale, ended, dismissed), once per activity.
    @MainActor static func follow(_ activity: Activity<BarkbellWorkoutAttributes>) {
        guard following.insert(activity.id).inserted else { return }
        noteActivity(activity.activityState, id: activity.id)
        Task { @MainActor in
            for await state in activity.activityStateUpdates { noteActivity(state, id: activity.id) }
            following.remove(activity.id)
        }
    }

    static func noteActivity(_ state: ActivityState, id: String, at date: Date = Date()) {
        guard let store else { return }
        // "active", "stale", "ended", "dismissed" (and "pending" on iOS 26).
        let line = "\(date.formatted(date: .omitted, time: .standard)) \(String(describing: state)) (\(id.prefix(4)))"
        store.set(Array(((store.stringArray(forKey: activityKey) ?? []) + [line]).suffix(8)), forKey: activityKey)
    }

    /// Oldest first.
    static var activityLines: [String] { store?.stringArray(forKey: activityKey) ?? [] }

    /// The admin panel's line: the panel's last three states and the extension's last memory note.
    static var summary: String {
        let states = activityLines.suffix(3)
        return "Panel states: " + (states.isEmpty ? "none since install" : states.joined(separator: " → "))
            + " · widget memory: " + (memoryLines.last
                ?? (memoryURL == nil ? "no App Group container in the app" : "not drawn since install"))
    }
}
