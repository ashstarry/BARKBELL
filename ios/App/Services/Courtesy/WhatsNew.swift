// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The bundled per-version "what's new" list (`WhatsNew.json`: version → `{"en": [lines], "es": [lines]}`).
/// At most three lines are shown; a version without an entry shows nothing.
struct WhatsNew: Equatable {
    let entries: [String: [String: [String]]]

    static let maxLines = 3

    static let bundled: WhatsNew = {
        guard let url = Bundle.main.url(forResource: "WhatsNew", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return WhatsNew(entries: [:]) }
        return (try? WhatsNew(data: data)) ?? WhatsNew(entries: [:])
    }()

    init(entries: [String: [String: [String]]]) { self.entries = entries }
    init(data: Data) throws { entries = try JSONDecoder().decode([String: [String: [String]]].self, from: data) }

    /// The lines of `version` in the language (English when the language has none), at most three; empty when none.
    func lines(for version: String, spanish: Bool) -> [String] {
        guard let entry = entries[version] else { return [] }
        let lines = (spanish ? entry["es"] : nil) ?? entry["en"] ?? []
        return Array(lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(Self.maxLines))
    }

    func has(_ version: String) -> Bool { !lines(for: version, spanish: false).isEmpty }
}
