// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Looks up the shared string tables (`Rest.xcstrings`, `Widget.xcstrings`, compiled into both the app and the widget
/// extension) in the app's own language setting rather than the system's, the way `TrainingCopy` does in the app.
enum SharedCopy {
    enum Table: String { case rest = "Rest", widget = "Widget", lock = "LockLogger" }

    static func text(_ key: String, _ table: Table, language: String, _ values: String...) -> String {
        text(key, table, language: language, values: values)
    }

    static func text(_ key: String, _ table: Table, language: String, values: [String]) -> String {
        let bundle = Bundle.main.path(forResource: language.hasPrefix("es") ? "es" : "en", ofType: "lproj")
            .flatMap(Bundle.init(path:)) ?? .main
        let format = bundle.localizedString(forKey: key, value: key, table: table.rawValue)
        guard !values.isEmpty else { return format }
        return String(format: format, arguments: values)
    }
}
