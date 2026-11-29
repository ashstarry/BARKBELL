// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The Terms of Use and Health & Safety Notice as the app shows them (`Terms.json`; the same text goes on the
/// website). The pact is style; this document and the Privacy Policy are the agreement (docs/02 §5.51, docs/14):
/// everything the pact says about safety is written out here in full.
struct TermsDocument: Decodable, Equatable {
    struct Section: Decodable, Equatable {
        let title: String
        let paragraphs: [String]
    }
    struct Text: Decodable, Equatable {
        /// "The short version": one line each.
        let summary: [String]
        let sections: [Section]
    }
    /// Raised when the meaning changes; stored with the date when the pact is signed.
    let version: Int
    /// ISO date of this version ("2026-11-27").
    let updated: String
    let en: Text
    let es: Text

    func text(spanish: Bool) -> Text { spanish ? es : en }

    static let bundled: TermsDocument? = {
        guard let url = Bundle.main.url(forResource: "Terms", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TermsDocument.self, from: data)
    }()
}

/// Which version of the terms was accepted and when (this device only; evidence of the acceptance, and the way a
/// later version knows whether to announce itself).
enum TermsAcceptance {
    static let versionKey = "terms.acceptedVersion"
    static let dateKey = "terms.acceptedAt"

    static func record(version: Int, at date: Date, defaults: UserDefaults = .standard) {
        defaults.set(version, forKey: versionKey)
        defaults.set(date.timeIntervalSince1970, forKey: dateKey)
    }

    static func accepted(defaults: UserDefaults = .standard) -> (version: Int, at: Date)? {
        guard defaults.object(forKey: versionKey) != nil else { return nil }
        return (defaults.integer(forKey: versionKey), Date(timeIntervalSince1970: defaults.double(forKey: dateKey)))
    }
}
