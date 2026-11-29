// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym frontend/src/lib/exercise-substitutes.js at e4a68a94.
import Foundation

/// Ordered substitute suggestions for the workout picker. Every returned id belongs to the shipped roster.
public struct ExerciseSubstitutes: Sendable {
    /// Reviewed substitute families keyed by movement pattern.
    public let families: [String: [String]]
    private let familyOf: [String: String]
    private let allowed: Set<String>

    /// Loads reviewed families. A caller allowlist narrows the shipped roster for both suggestion paths.
    public init(allowedIDs: Set<String>? = nil) throws {
        let tables: PlannerTables = try plannerResource("PlannerTables")
        families = tables.families
        familyOf = Dictionary(uniqueKeysWithValues: tables.families.flatMap { family, ids in ids.map { ($0, family) } })
        let shipped = Set(try ExerciseCatalogue().exercises.map(\.id))
        allowed = allowedIDs.map(shipped.intersection) ?? shipped
    }

    /// Finds up to three non-custom alternatives sharing a reviewed movement family and target.
    public func suggested(_ candidates: [ExerciseMovement], for exercise: ExerciseMovement?) -> [ExerciseMovement] {
        guard let ex = exercise, !ex.custom, !ex.target.isEmpty, let family = familyOf[ex.id] else { return [] }
        return Array(
            candidates.lazy.filter {
                allowed.contains($0.id) && !$0.custom && $0.id != ex.id && $0.target == ex.target
                    && familyOf[$0.id] == family
            }.prefix(3))
    }

    /// Falls back from exact target and category to overlapping muscles, then to a cross-category target.
    public func related(_ candidates: [ExerciseMovement], for exercise: ExerciseMovement?) -> [ExerciseMovement] {
        guard let ex = exercise, !ex.target.isEmpty, !ex.category.isEmpty else { return [] }
        let others = candidates.filter { allowed.contains($0.id) && $0.id != ex.id }
        let sameType = others.filter { $0.category == ex.category }
        let sameMuscle = sameType.filter { $0.target == ex.target }
        if !sameMuscle.isEmpty { return Array(sameMuscle.prefix(3)) }
        let muscles = Set(([ex.target, ex.mainMuscle] + ex.secondaryMuscles).filter { !$0.isEmpty })
        let related = sameType.filter { !muscles.isDisjoint(with: [$0.target, $0.mainMuscle] + $0.secondaryMuscles) }
        return Array((related.isEmpty ? others.filter { $0.target == ex.target } : related).prefix(3))
    }
}
