import CardEngine
// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

extension WorkoutSet {
  /// Converts catalogue movement metadata to the same settlement evidence in the app and simulator.
  static func classified(
    id: String, name originalName: String, bodyPart: String, equipment: String, machine: Bool
  ) -> Self {
    var set = Self(exerciseID: id)
    let name = originalName.lowercased().replacingOccurrences(of: "-", with: " ")
    switch bodyPart.lowercased() {
    case "upper legs", "lower legs", "hips", "thighs": set.region = .lower
    case "upper arms", "lower arms", "chest", "shoulders", "back", "forearms", "upper back":
      set.region = .upper
    case "waist", "core", "abdominals": set.region = .core
    default: break
    }
    switch equipment.lowercased() {
    case "barbell", "olympic barbell", "ez barbell", "trap bar": set.equipment = .barbell
    case "dumbbell": set.equipment = .dumbbell
    case "cable": set.equipment = .cable
    case "body weight": set.equipment = .bodyweight
    default: if machine { set.equipment = .fixedMachine }
    }
    if name.contains("squat") { set.movements.insert(.squat) }
    if name.contains("split squat") || name.contains("lunge") {
      set.movements.insert(.splitSquatOrLunge)
    }
    if name.contains("hip thrust") { set.movements.insert(.hipThrust) }
    if name.contains("deadlift") { set.movements.insert(.deadlift) }
    if name.contains("bench press") || name.contains("chest press") {
      set.movements.insert(.benchOrChestPress)
    }
    if name.contains("row") || name.contains("pulldown") || name.contains("pull up")
      || name.contains("chin up")
    {
      set.movements.formUnion([.backRowPulldownPullup, .pulling])
    }
    if name.contains("shoulder press") || name.contains("overhead press")
      || name.contains("military press") || name.contains("lateral raise")
    {
      set.movements.insert(.shoulderPressOrLateralRaise)
    }
    if set.region == .upper && (name.contains("curl") || name.contains("pushdown")) {
      set.movements.insert(.curlOrPushdown)
    }
    if name.contains("pull up") || name.contains("chin up") || name.contains("dip")
      || name.contains("push up")
    {
      set.movements.insert(.pullupDipPushup)
    }
    if name.contains("face pull") || name.contains("reverse fly") {
      set.movements.insert(.facePullOrReverseFly)
    }
    if name.contains("calf raise") { set.movements.insert(.calfRaise) }
    return set
  }
}
