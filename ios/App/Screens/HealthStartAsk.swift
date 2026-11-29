// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import HealthKit
import SwiftUI
import UIKit

/// The first START asks for Apple Health once (docs/02 §5.55, the founder 2026-11-28): the coach can only speak with
/// the phone locked (TASK-032) once BARKBELL may save workouts to Health, and iOS only grants that on its own sheet.
///
/// Order at START: short night → Rest Shield → this → the workout. Nothing has started while this is up: no workout,
/// no clock, no bell, no coach. The paper says why (words only); "Allow in Health" closes it and raises the system
/// sheet; when that sheet goes (whatever was chosen) the workout starts as always, bell, entrance and opening line
/// once each. "Not now" starts at once and leaves the system sheet unused (Settings can still raise it).
enum HealthStartAsk {
    /// Device-only: the paper was answered once on this device.
    static let askedKey = "health.startAsked"

    struct Facts: Equatable {
        /// No workout is running: this START begins a new one.
        var fresh = true
        /// iOS 26 or later (the phone's own workout session).
        var systemSupports = true
        var healthAvailable = true
        /// iOS has not shown its sheet for saving workouts yet.
        var undetermined = true
        var asked = false
        /// UI tests, screen fixtures, unit-test hosts.
        var inert = false
    }

    /// The rule. Pure.
    static func due(_ facts: Facts) -> Bool {
        facts.fresh && !facts.inert && facts.systemSupports && facts.healthAvailable && facts.undetermined && !facts.asked
    }

    @MainActor static func facts(fresh: Bool, defaults: UserDefaults = .standard) -> Facts {
        var supports = false
        if #available(iOS 26, *) { supports = true }
        let available = HKHealthStore.isHealthDataAvailable()
        return Facts(
            fresh: fresh, systemSupports: supports, healthAvailable: available,
            undetermined: available && HKHealthStore().authorizationStatus(for: HKWorkoutType.workoutType()) == .notDetermined,
            asked: defaults.bool(forKey: askedKey), inert: LockedVoice.inert)
    }

    /// The system sheet, then the two things the answer means: workouts saved to Health (the switch in Settings follows
    /// what iOS reports), and the locked voice (it reads the same permission when the workout starts).
    @MainActor static func askSystem(services: WorkoutSystemServices?) async {
        if let services {
            try? await services.setHealthWriteEnabled(true)
            let allowed = HKHealthStore().authorizationStatus(for: HKWorkoutType.workoutType()) == .sharingAuthorized
            if !allowed { try? await services.setHealthWriteEnabled(false) }
        } else {
            try? await HealthAccess.request()
        }
    }

    /// The system sheet has gone and the app is in front again: only then may the waiting workout start (a user who
    /// left the app while the sheet was up comes back to the home, not into a workout).
    @MainActor static var appInFront: Bool { UIApplication.shared.applicationState == .active }
}

/// The paper before the system sheet: the same paper as the Rest Shield's (`ShieldStartSheet`).
struct HealthStartSheet: View {
    let allow: () -> Void
    let notNow: () -> Void
    @Environment(\.locale) private var locale
    @State private var height: CGFloat = 0
    private var copy: TrainingCopy { .init(locale: locale) }

    var body: some View {
        LoggerPaperSheet(height: $height) {
            BBSwapTitle(copy.text("health.start.title")).padding(.top, 6)
            Text(verbatim: copy.text("health.start.body"))
                .font(BBFont.face(.barlow(700), 16, relativeTo: .body)).foregroundStyle(BBColor.paperCaption)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4).padding(.bottom, 14)
            VStack(spacing: 7) {
                Button(action: allow) {
                    BBSwapRow(Text(verbatim: copy.text("health.start.go")), lit: true, leading: { EmptyView() }) {
                        BBIcon(.arrow, size: 18, stroke: 3)
                    }
                }
                // The system sheet follows, not the bell: the big key's own click.
                .buttonStyle(BBPressStyle()).bbKeySound(.big).accessibilityIdentifier("health.start.go")
                Button(action: notNow) {
                    BBSwapRow(Text(verbatim: copy.text("health.start.stay")), leading: { EmptyView() }) { EmptyView() }
                }
                // The workout starts at once: START's bell is its sound.
                .buttonStyle(BBPressStyle()).bbKeySound(.none).accessibilityIdentifier("health.start.stay")
            }
        }
    }
}
