// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// TASK-019: the build's flavour and every identifier that follows from it (bundle ids, App Groups, URL schemes).
///
/// Compiled into the phone app, its widget extension, the watch app and the watch widgets. The values come from the
/// running bundle's Info.plist, which the build fills from `ios/tools/release/Flavor.xcconfig` (the one source of the
/// strings). The fallback below (`derive`) is used only where no Info.plist key exists (a bare test host); it follows
/// the same rule and `BuildIdentityTests` proves both agree.
enum BuildIdentity {
    /// The two installable builds.
    enum Flavor: String, CaseIterable, Sendable {
        /// The app as a user gets it.
        case normal
        /// The same app plus the admin panel; installs next to the normal one.
        case admin
    }

    /// Every identifier of one flavour.
    struct Identifiers: Equatable, Sendable {
        let bundleID, widgetsBundleID, watchBundleID, watchWidgetsBundleID: String
        let appGroup, watchGroup: String
        let urlScheme, watchURLScheme: String
    }

    /// The normal flavour's identifiers: the fallback for code that has no Info.plist key to read (a bare test host).
    /// The rule is `Flavor.xcconfig`'s; `BuildIdentityTests` proves both agree.
    static let normalFallback = Identifiers(
        bundleID: "app.barkbell.ios", widgetsBundleID: "app.barkbell.ios.widgets",
        watchBundleID: "app.barkbell.ios.watchkitapp", watchWidgetsBundleID: "app.barkbell.ios.watchkitapp.widgets",
        appGroup: "group.app.barkbell.ios", watchGroup: "group.app.barkbell.watch",
        urlScheme: "barkbell", watchURLScheme: "barkbellwatch")

    #if DEBUG || BARKBELL_ADMIN
    /// The rule of `Flavor.xcconfig` for both flavours (the admin build reads its Info.plist; this is for the tests and
    /// the panel). Not in the normal Release app, which knows nothing of the admin flavour.
    static func derive(_ flavor: Flavor) -> Identifiers {
        guard flavor == .admin else { return normalFallback }
        let n = normalFallback
        return Identifiers(
            bundleID: n.bundleID + ".admin", widgetsBundleID: n.bundleID + ".admin.widgets",
            watchBundleID: n.bundleID + ".admin.watchkitapp", watchWidgetsBundleID: n.bundleID + ".admin.watchkitapp.widgets",
            appGroup: n.appGroup + ".admin", watchGroup: n.watchGroup + ".admin",
            urlScheme: n.urlScheme + "-admin", watchURLScheme: n.watchURLScheme + "-admin")
    }

    /// The home-screen name of a flavour.
    static func displayName(_ flavor: Flavor) -> String { flavor == .admin ? "BB ADMIN" : "BARKBELL" }
    #endif

    private static func info(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String, !value.isEmpty,
              !value.hasPrefix("$(") else { return nil }
        return value
    }

    /// The running build's flavour (`BarkbellFlavor` in Info.plist).
    static var flavor: Flavor { info("BarkbellFlavor").flatMap(Flavor.init(rawValue:)) ?? .normal }
    static var isAdmin: Bool { flavor == .admin }
    /// What to use when a key is missing: the normal flavour's values (every real target has the keys).
    private static var derived: Identifiers { normalFallback }

    /// The phone app's bundle id (also the logging subsystem and the defaults domain).
    static var bundleID: String {
        // The phone app's own id; extensions and the watch read their app's id from the key instead.
        info("BarkbellAppBundleID") ?? derived.bundleID
    }
    /// The App Group of the phone app and its widgets.
    static var appGroup: String { info("BarkbellAppGroup") ?? derived.appGroup }
    /// The App Group of the watch app and its widgets.
    static var watchGroup: String { info("BarkbellWatchGroup") ?? derived.watchGroup }
    /// The phone app's URL scheme (widget and Live Activity taps).
    static var urlScheme: String { info("BarkbellURLScheme") ?? derived.urlScheme }
    /// The watch app's URL scheme (watch widget taps).
    static var watchURLScheme: String { info("BarkbellWatchURLScheme") ?? derived.watchURLScheme }
    /// A link into the phone app: `<scheme>://<path>`.
    static func url(_ path: String) -> URL? { URL(string: urlScheme + "://" + path) }
    /// A link into the watch app: `<scheme>://<path>`.
    static func watchURL(_ path: String) -> URL? { URL(string: watchURLScheme + "://" + path) }
    /// The git commit the build came from ("unknown" when the build was not made by the release scripts).
    static var gitCommit: String { info("BarkbellGitCommit") ?? "unknown" }
    /// Marketing version and build number.
    static var version: String { info("CFBundleShortVersionString") ?? "?" }
    static var build: String { info("CFBundleVersion") ?? "?" }
}
