// SPDX-License-Identifier: AGPL-3.0-only
import HealthKit
import WatchLink

extension HealthActivity {
  /// The HealthKit workout type both sides use for this activity (the watch's session, the phone's wake).
  var workoutType: HKWorkoutActivityType {
    switch self {
    case .strength: .traditionalStrengthTraining
    case .running: .running
    case .walking: .walking
    case .cycling: .cycling
    case .rowing: .rowing
    case .elliptical: .elliptical
    case .stairClimbing: .stairClimbing
    case .jumpRope: .jumpRope
    case .skiing: .crossCountrySkiing
    case .swimming: .swimming
    case .intervals: .highIntensityIntervalTraining
    case .other: .other
    }
  }
}
