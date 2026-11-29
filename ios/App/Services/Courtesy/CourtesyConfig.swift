// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import UIKit

/// The two build settings TASK-017 reads (`BARKBELL_SUPPORT_EMAIL`, `BARKBELL_APP_STORE_ID`), passed into the app's
/// Info.plist (`BarkbellSupportEmail`, `BarkbellAppStoreID`) from the git-ignored `ios/Local.xcconfig`. A checkout
/// without that file builds with both empty: the rows that need them are hidden and the rating ask never appears.
struct CourtesyConfig: Equatable {
    var supportEmail: String
    var appStoreID: String

    static var bundled: CourtesyConfig {
        func value(_ key: String) -> String {
            let raw = (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "").trimmingCharacters(in: .whitespaces)
            // An unexpanded "$(…)" means the setting was never defined.
            return raw.hasPrefix("$(") ? "" : raw
        }
        var config = CourtesyConfig(supportEmail: value("BarkbellSupportEmail"), appStoreID: value("BarkbellAppStoreID"))
        #if DEBUG
        // Screenshots and UI tests: `-courtesy-app-id 123` / `-courtesy-mail a@b.c` stand in for the build settings.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-courtesy-app-id"), args.indices.contains(i + 1) { config.appStoreID = args[i + 1] }
        if let i = args.firstIndex(of: "-courtesy-mail"), args.indices.contains(i + 1) { config.supportEmail = args[i + 1] }
        #endif
        return config
    }

    /// Digits only: App Store ids are numbers.
    var hasAppStoreID: Bool { !appStoreID.isEmpty && appStoreID.allSatisfy(\.isNumber) }
    var hasSupportEmail: Bool { supportEmail.contains("@") }

    /// The App Store's write-a-review page for the app (nil without an id).
    var reviewURL: URL? {
        hasAppStoreID ? URL(string: "https://apps.apple.com/app/id\(appStoreID)?action=write-review") : nil
    }
    /// The app's App Store page, for "Share BARKBELL" (nil without an id).
    var storeURL: URL? { hasAppStoreID ? URL(string: "https://apps.apple.com/app/id\(appStoreID)") : nil }

    /// The app's marketing version ("1.0").
    static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
}
