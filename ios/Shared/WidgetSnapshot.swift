// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// What the app tells the home-screen and lock-screen widgets (`docs/05` §8.1). The app writes it into the shared
/// App Group container whenever something the widgets show may have changed; the widget extension never reads the
/// training database. Everything the timeline needs for the next days is in here, so the widgets keep stepping
/// through the coach's moods even if the app is never opened again.
struct CoachWidgetSnapshot: Codable, Equatable, Sendable {
    /// One local calendar day of the plan, keyed `yyyy-MM-dd` in the writer's time zone.
    struct Day: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable {
            /// A planned training day.
            case training
            /// A planned rest day (or a session that was moved or cancelled).
            case rest
            /// Excused: ended early because the user felt unwell, or chose "rest today" after a short night.
            case excused
            /// The plan row says completed or made up, whether or not a finish time is known.
            case trained
        }
        var date: String
        var kind: Kind
        /// The session's display name in the snapshot's language ("Lower body B"), training days only.
        var name: String?
    }
    /// A finished workout, as the widget needs it.
    struct Finish: Codable, Equatable, Sendable {
        var at: Date
        /// Ended through "not feeling well": the day is excused, the coach is caring.
        var unwell: Bool = false
    }

    static let currentVersion = 1
    var version = CoachWidgetSnapshot.currentVersion
    /// False until onboarding has created a profile: the widgets invite the user in.
    var onboarded: Bool
    /// `mack`, `roxie`, `rocco` or `vera`.
    var coach: String
    /// `chill`, `drill` or `savage`.
    var tier: String
    /// `en` or `es` (the app's own language setting, not the system's).
    var language: String
    /// Locale used to format times and weekdays (`en_US` / `es_US`, as the app does).
    var localeIdentifier: String
    /// T: the user's usual training start in minutes after midnight (the reminder plan's time + 30; 18:00 unknown).
    var startMinute: Int = 18 * 60
    /// First day the plan counts from (the pact); missed days are never counted before it.
    var firstDay: String?
    /// The stored streak and the last calendar day the app has evaluated it through (`StreakState`).
    var streak: Int = 0
    var streakThrough: String?
    /// Finished workouts of the last weeks (abandoned ones excluded).
    var finishes: [Finish] = []
    /// A workout in progress started at this time.
    var activeSince: Date?
    /// Rest Shield span, inclusive days (`shieldThrough` nil with a start = open-ended).
    var shieldFrom: String?
    var shieldThrough: String?
    /// Explicit plan for a window around today (past weeks for missed-day counting, the coming week).
    var days: [Day] = []
    /// ISO weekday (Monday = 1) → session name, for days after the explicit window. Missing weekday = rest.
    var weekly: [Int: String] = [:]
    /// The coach's lines per mood pool (`morning`, `afternoon`, `evening`, `done`, `rest`, `shield`, `unwell`, `idle`),
    /// already resolved for the coach, tier, language and form of address. `{days}` is filled in by the widget.
    var lines: [String: [String]] = [:]
}

extension CoachWidgetSnapshot {
    /// The App Group both the app and the widget extension are entitled to.
    static let appGroup = BuildIdentity.appGroup
    static let fileName = "widget-snapshot.json"

    /// The snapshot file in the shared container, or nil when the App Group is unavailable (unsigned builds).
    static var sharedURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent(fileName)
    }

    static func read(from url: URL? = sharedURL) -> CoachWidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder.widget.decode(CoachWidgetSnapshot.self, from: data),
              value.version == currentVersion else { return nil }
        return value
    }

    /// Writes atomically. Returns false when there is no shared container or the write failed.
    @discardableResult func write(to url: URL? = sharedURL) -> Bool {
        guard let url, let data = try? JSONEncoder.widget.encode(self) else { return false }
        do { try data.write(to: url, options: .atomic); return true } catch { return false }
    }

    /// A snapshot for someone who has not onboarded yet, in the system's language.
    static func invitation(preferred languages: [String] = Locale.preferredLanguages) -> CoachWidgetSnapshot {
        let es = languages.first?.hasPrefix("es") == true
        return CoachWidgetSnapshot(onboarded: false, coach: "mack", tier: "chill", language: es ? "es" : "en",
                              localeIdentifier: es ? "es_US" : "en_US")
    }
}

extension JSONEncoder {
    static var widget: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }
}
extension JSONDecoder {
    static var widget: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }
}
