// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import UIKit

/// "Tell us what's wrong" (TASK-017 Part G): a mail draft to the support address with the app version, iOS version,
/// device model, language and coach below a line — and nothing else: no workout data, no identifiers.
struct SupportMail: Equatable {
    let to: String
    let subject: String
    let body: String

    struct Details: Equatable {
        var appVersion: String
        var osVersion: String
        var device: String
        var language: String
        var coach: String

        @MainActor static func current(language: String, coach: String) -> Details {
            let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            return Details(appVersion: build.map { "\(short) (\($0))" } ?? short,
                           osVersion: UIDevice.current.systemName + " " + UIDevice.current.systemVersion,
                           device: modelIdentifier(), language: language, coach: coach.capitalized)
        }

        /// "iPhone17,2" (the simulator reports the phone it simulates).
        static func modelIdentifier() -> String {
            if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
            var info = utsname()
            uname(&info)
            return withUnsafeBytes(of: &info.machine) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
        }
    }

    /// The draft: an empty space to write in, then the line and the details (labels in the app's language).
    static func draft(to: String, details: Details, copy: TrainingCopy) -> SupportMail {
        let lines = [
            copy.text("courtesy.mail.app") + ": " + details.appVersion,
            copy.text("courtesy.mail.os") + ": " + details.osVersion,
            copy.text("courtesy.mail.device") + ": " + details.device,
            copy.text("courtesy.mail.language") + ": " + details.language,
            copy.text("courtesy.mail.coach") + ": " + details.coach,
        ]
        let body = "\n\n\n" + "—— " + copy.text("courtesy.mail.line") + " ——\n" + lines.joined(separator: "\n")
        return SupportMail(to: to, subject: copy.text("courtesy.mail.subject"), body: body)
    }

    /// The `mailto:` fallback when this device has no Mail account.
    var mailtoURL: URL? {
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = to
        parts.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        return parts.url
    }
}
