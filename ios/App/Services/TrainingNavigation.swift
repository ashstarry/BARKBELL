// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

enum TrainingRoute: Hashable, Identifiable {
    case workout(UUID), cardio(UUID), detail(String), setup
    var id: Self { self }
}

@MainActor @Observable
final class TrainingNavigation {
    var route: TrainingRoute?
    var finishedWorkoutID: UUID?
    private var previous: TrainingRoute?

    func showWorkout(_ id: UUID) { previous = nil; route = .workout(id) }
    func showCardio(_ id: UUID) { previous = nil; route = .cardio(id) }
    func showDetail(_ exerciseID: String) { previous = route; route = .detail(exerciseID) }
    func showSetup() { previous = nil; route = .setup }
    func close() { route = previous; previous = nil }
    func finish(workoutID: UUID) { previous = nil; finishedWorkoutID = workoutID; route = nil }
}
