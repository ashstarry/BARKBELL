// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftUI

/// Full-screen entry points shared by the binder, the logger and onboarding.
enum RewardRoute: Hashable, Identifiable {
    case workout(UUID)
    case waiting
    case starter

    var id: Self { self }
}

@MainActor
final class RewardNavigation: ObservableObject {
    @Published private(set) var request: RewardRoute?

    func showResult(workoutID: UUID) { request = .workout(workoutID) }
    func showWaitingPacks() { request = .waiting }
    func showStarterGift() { request = .starter }

    func takeRequest() -> RewardRoute? {
        defer { request = nil }
        return request
    }
}
