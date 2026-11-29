// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym frontend/src/lib/machine-kinds.js at e4a68a94.
import Foundation

/// A member of the machine picker, with aggregate coverage across the upstream index.
public struct MachineKind: Codable, Sendable {
    /// Stable identifier, including any leading zeroes.
    public let id: String
    /// Machine picker section id.
    public let group: String
    /// Upstream semantic icon key.
    public let icon: String
    /// Reviewed English search aliases.
    public let aliases: [String]
    /// Coarse equipment values represented by this machine kind.
    public let equipment: [String]
    /// Localized picker label.
    public let label: ExerciseLabel
    /// Number of exercises in the full upstream index assigned to this kind.
    public let count: Int
}

/// A machine picker section, in upstream display order.
public struct MachineGroup: Codable, Sendable {
    /// Stable identifier, including any leading zeroes.
    public let id: String
    /// Localized picker label.
    public let label: ExerciseLabel
}

/// Consistent coarse and refined profile fields to persist together.
public struct MachineSelection: Codable, Equatable, Sendable {
    /// Coarse equipment values synchronized with the chosen kinds.
    public let equipment: [String]
    /// Refined machine-kind ids, in picker order.
    public let machines: [String]
}

struct PlannerTables: Decodable {
    let equipment: [String]
    let groups: [MachineGroup]
    let kinds: [MachineKind]
    let families: [String: [String]]
    let awayPlans: [String]
    let templates: [StarterTemplate]
    let programmes: [StarterProgrammeDefinition]
}

/// Machine classification and profile editing, backed by the upstream 27-kind taxonomy.
public struct MachineKinds: Sendable {
    /// Four coarse equipment values covered by the machine taxonomy.
    public static let equipment = ["leverage machine", "sled machine", "smith machine", "assisted"]
    /// Sections in machine-picker order.
    public let groups: [MachineGroup]
    /// Machine choices in picker order.
    public let kinds: [MachineKind]
    let allEquipment: [String]

    /// Loads the taxonomy, aliases and upstream equipment-to-kind mapping.
    public init() throws {
        let tables: PlannerTables = try plannerResource("PlannerTables")
        kinds = tables.kinds
        groups = tables.groups
        allEquipment = tables.equipment
    }

    /// Returns a known kind, the partner-assisted sentinel "none", or nil.
    public func kind(of exercise: ExerciseMovement) -> String? {
        guard Self.equipment.contains(exercise.equipment), let id = exercise.machineKind,
            id == "none" || kinds.contains(where: { $0.id == id })
        else { return nil }
        return id
    }

    /// Deduplicates a saved selection, drops unknown ids, and restores picker order.
    public func profileMachines(_ machines: [String]) -> [String] {
        kinds.map(\.id).filter(machines.contains)
    }

    /// Lists machine kinds covered by coarse equipment values.
    public func kinds(forEquipment equipment: [String]) -> [String] {
        kinds.filter { !Set($0.equipment).isDisjoint(with: equipment) }.map(\.id)
    }

    /// Resolves the machines reachable from a new or legacy profile.
    public func machines(of profile: EquipmentProfile) -> [String] {
        let chosen = profileMachines(profile.machines ?? [])
        return chosen.isEmpty ? kinds(forEquipment: profile.equipment) : chosen
    }

    /// Produces the machine ids and synchronized coarse equipment list for a picker selection.
    public func fields(equipment: [String], machines: [String]) -> MachineSelection {
        let selected = kinds.filter { machines.contains($0.id) }
        let coarse = Set(selected.flatMap(\.equipment))
        return MachineSelection(
            equipment: equipment.filter { !Self.equipment.contains($0) } + Self.equipment.filter(coarse.contains),
            machines: selected.map(\.id))
    }

    /// Returns a revised selection when the gym previously included this machine.
    public func removing(_ id: String, from profile: EquipmentProfile) -> MachineSelection? {
        let have = machines(of: profile)
        guard have.contains(id) else { return nil }
        return fields(equipment: profile.equipment, machines: have.filter { $0 != id })
    }

    /// Identifies the machine the active exercise can remove from a saved profile.
    public func removableKind(_ exercise: ExerciseMovement, in profile: EquipmentProfile?) -> String? {
        guard let profile, !profile.id.isEmpty, let id = kind(of: exercise), id != "none",
            machines(of: profile).contains(id)
        else { return nil }
        return id
    }

    /// Localized short count for the equipment screen.
    public func summary(_ profile: EquipmentProfile, language: ExerciseLanguage = .english) -> String {
        let n = machines(of: profile).count
        if n == kinds.count { return language == .spanish ? "Todas las máquinas" : "All machines" }
        if n == 0 { return language == .spanish ? "Sin máquinas" : "No machines" }
        let noun = language == .spanish ? (n == 1 ? "máquina" : "máquinas") : (n == 1 ? "machine" : "machines")
        return "\(n) \(noun)"
    }

    /// Searches localized labels, English ids and the reviewed equipment aliases.
    public func search(_ query: String, language: ExerciseLanguage = .english) -> [MachineKind] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return kinds }
        return kinds.filter {
            $0.label.text(language).lowercased().contains(q)
                || $0.id.replacingOccurrences(of: "-", with: " ").contains(q)
                || $0.aliases.contains { $0.contains(q) || (q.count > 2 && $0.count > 2 && q.contains($0)) }
        }
    }
}
