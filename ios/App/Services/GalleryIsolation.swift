// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

extension ProcessInfo {
    /// Only the explicit, fresh, in-memory screenshot harness is isolated from device services.
    var isFreshGalleryFixture: Bool {
        #if DEBUG
        ["-shell-testing", "-training-fresh", "-ui-fixture"].allSatisfy(arguments.contains)
        #else
        false
        #endif
    }
}
