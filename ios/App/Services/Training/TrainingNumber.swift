// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// All numeric fields and inputs use the same US separators in both shipping languages.
enum TrainingNumber {
    static let locale = Locale(identifier: "en_US")
    static func appLocale(for language: String) -> Locale {
        Locale(identifier: language.hasPrefix("es") ? "es_US" : "en_US")
    }

    static func count(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    static var decimalKey: String { locale.decimalSeparator ?? "." }
    static func format(_ value: Double, decimals: Int = 1, grouping: Bool = true) -> String {
        value.formatted(.number.locale(locale).grouping(grouping ? .automatic : .never)
            .precision(.fractionLength(0...decimals)))
    }
}
