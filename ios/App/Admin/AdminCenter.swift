// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import BarkbellData
import Foundation
import Observation
import OSLog
import SwiftData
import SwiftUI
import UIKit

/// TASK-019: what the admin panel works with. The shell registers its stores here once they are open (the one hook in
/// `ShellRoot.openStores`); the app registers its system services and iCloud service (`BarkbellApp.init`).
@MainActor @Observable final class AdminCenter {
    static let shared = AdminCenter()

    private(set) var container: ModelContainer?
    private(set) var cards: CardStore?
    private(set) var training: TrainingStore?
    private(set) var coach: CoachSession?
    private(set) var rest: RestSession?
    private(set) var navigation: TrainingNavigation?
    private(set) var rewards: RewardNavigation?
    @ObservationIgnored var systemServices: WorkoutSystemServices?
    @ObservationIgnored var cloud: CloudSync?
    @ObservationIgnored private(set) var showTab: (BBTabChoice) -> Void = { _ in }
    /// The panel's last line ("what it did").
    var message: String?
    /// The clock offset as the banner shows it (refreshed by every clock action).
    private(set) var offset: TimeInterval = 0 {
        didSet { AdminOverlay.shared.layout() }
    }
    /// Whether the panel is open (the overlay window grows to the screen).
    var open = false {
        didSet { AdminOverlay.shared.layout() }
    }

    /// The tabs the panel can switch to.
    enum BBTabChoice { case train, plan, cards, log, body }

    func attach(container: ModelContainer, cards: CardStore, training: TrainingStore, coach: CoachSession,
                rest: RestSession, navigation: TrainingNavigation, rewards: RewardNavigation,
                showTab: @escaping (BBTabChoice) -> Void) {
        // The app's own gym only (an iCloud arrival scene runs a second shell on an in-memory gym).
        guard self.container == nil || self.container === container else { return }
        self.container = container
        self.cards = cards
        self.training = training
        self.coach = coach
        self.rest = rest
        self.navigation = navigation
        self.rewards = rewards
        self.showTab = showTab
        offset = AppClock.offset
        #if BARKBELL_ADMIN
        AdminOverlay.shared.install()
        #endif
    }

    var actions: AdminActions? {
        guard let container, let cards, let training else { return nil }
        return AdminActions(container: container, cards: cards, training: training, rest: rest)
    }

    /// Run one panel action and show its line. Failures show their description.
    func run(_ name: String, _ body: (AdminActions) throws -> String) {
        guard let actions else { return say("The gym is not open yet.") }
        do { say(try body(actions)) } catch { say("\(name): \(String(describing: error))") }
        offset = AppClock.offset
    }

    func runAsync(_ name: String, _ body: @escaping (AdminActions) async throws -> String) {
        guard let actions else { return say("The gym is not open yet.") }
        Task { @MainActor in
            do { say(try await body(actions)) } catch { say("\(name): \(String(describing: error))") }
            offset = AppClock.offset
        }
    }

    func say(_ line: String) {
        message = line
        AdminLog.note(line)
    }

    /// Close the panel and show a route of the shell (a workout, a result, the packs).
    func closeAndShow(_ route: () -> Void) {
        open = false
        route()
    }

    func refreshOffset() { offset = AppClock.offset }
}

/// The app's recent log lines (this process's unified log: `Logger` and `os_log` output, the watch link's notes).
enum AdminLog {
    private static let log = Logger(subsystem: BuildIdentity.bundleID, category: "admin")
    static func note(_ line: String) { log.notice("\(line, privacy: .public)") }

    /// The last `limit` lines since launch, oldest first.
    static func recent(limit: Int = 200) -> [String] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier) else { return ["(log not readable)"] }
        let start = store.position(timeIntervalSinceLatestBoot: 0)
        guard let entries = try? store.getEntries(at: start) else { return [] }
        let format = Date.FormatStyle().hour(.twoDigits(amPM: .omitted)).minute().second()
        var lines: [String] = []
        for case let entry as OSLogEntryLog in entries {
            lines.append("\(entry.date.formatted(format)) [\(entry.category)] \(entry.composedMessage)")
            if lines.count > limit * 4 { lines.removeFirst(lines.count - limit) }
        }
        return Array(lines.suffix(limit))
    }
}

/// The Info section's facts (no personal data: no team, no e-mail, no account, no gym content).
@MainActor struct AdminInfo {
    static func lines(container: ModelContainer?) -> [(String, String)] {
        let device = UIDevice.current
        var rows: [(String, String)] = [
            ("Flavour", BuildIdentity.flavor.rawValue),
            ("Version", "\(BuildIdentity.version) (\(BuildIdentity.build))"),
            ("Bundle id", Bundle.main.bundleIdentifier ?? "?"),
            ("Commit", BuildIdentity.gitCommit),
            ("Device", "\(Self.model) · \(device.systemName) \(device.systemVersion)"),
            ("App Group", BuildIdentity.appGroup),
            ("Clock", AdminActions.describe(AppClock.offset)),
        ]
        for configuration in container?.configurations ?? [] {
            let url = configuration.url
            rows.append(("Store \(configuration.name)", "\(url.lastPathComponent) · \(Self.size(of: url))"))
        }
        if let first = container?.configurations.first {
            rows.append(("Store folder", first.url.deletingLastPathComponent().path
                .replacingOccurrences(of: NSHomeDirectory(), with: "~")))
        }
        return rows
    }

    static var model: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// The store file plus its SQLite sidecars.
    static func size(of url: URL) -> String {
        let files = [url, URL(fileURLWithPath: url.path + "-wal"), URL(fileURLWithPath: url.path + "-shm")]
        let bytes = files.compactMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int }.reduce(0, +)
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// The text the share key exports.
    static func report(container: ModelContainer?) -> String {
        var text = "BARKBELL admin report\n"
        for (key, value) in lines(container: container) { text += "\(key): \(value)\n" }
        text += "\n— last log lines —\n" + AdminLog.recent().joined(separator: "\n") + "\n"
        return text
    }
}
#endif
