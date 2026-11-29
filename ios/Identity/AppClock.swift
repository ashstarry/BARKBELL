// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// TASK-019: the app's idea of "now". Every reader of the calendar clock (day ledger, streak, shield, missed-day shift,
/// month reward, reminder plan, widget timeline, low sleep, the screens' "today") takes its time from here.
///
/// In the normal Release build this is exactly `Date()`. Builds that carry the admin panel (`BARKBELL_ADMIN`, and
/// `DEBUG` for the unit tests) add an offset the panel sets ("cheat"): it is kept in the App Group, so the widget
/// extension follows it too. Rest timers, Live Activities and system notification triggers keep real time: code that
/// hands a store time to them converts it with `real(_:)` first.
enum AppClock {
    #if DEBUG || BARKBELL_ADMIN
    private static let lock = NSLock()
    private static var cached: TimeInterval?
    /// The defaults key of the offset in the App Group.
    static let offsetKey = "admin.clock.offset"
    /// Where the offset lives (the App Group, so the widgets see it). Tests swap in a private suite.
    nonisolated(unsafe) static var storage: UserDefaults? = UserDefaults(suiteName: BuildIdentity.appGroup) {
        didSet { lock.withLock { cached = nil } }
    }

    /// Seconds added to the real clock; 0 = real time.
    static var offset: TimeInterval {
        get {
            lock.withLock {
                if let cached { return cached }
                let value = storage?.double(forKey: offsetKey) ?? 0
                cached = value
                return value
            }
        }
        set {
            lock.withLock {
                cached = newValue
                if newValue == 0 { storage?.removeObject(forKey: offsetKey) } else { storage?.set(newValue, forKey: offsetKey) }
            }
        }
    }

    /// Forget the cached offset (another process — the app or the widgets — may have changed it).
    static func reload() { lock.withLock { cached = nil } }

    /// The app's "now": real time plus the offset.
    static func now() -> Date { Date().addingTimeInterval(offset) }
    /// A time on the app's clock as a real (wall-clock) time, for rest timers, Live Activities and notification triggers.
    static func real(_ date: Date) -> Date { date.addingTimeInterval(-offset) }
    /// A real time on the app's clock.
    static func app(_ date: Date) -> Date { date.addingTimeInterval(offset) }
    #else
    /// Nothing to reload in this build.
    @inline(__always) static func reload() {}
    /// The app's "now" (the real clock in this build).
    @inline(__always) static func now() -> Date { Date() }
    /// Identity in this build: the app's clock is the real clock.
    @inline(__always) static func real(_ date: Date) -> Date { date }
    /// Identity in this build: the app's clock is the real clock.
    @inline(__always) static func app(_ date: Date) -> Date { date }
    #endif
}
