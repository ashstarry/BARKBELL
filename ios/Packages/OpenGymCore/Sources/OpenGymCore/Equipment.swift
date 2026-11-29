// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym frontend/src/lib/equipment.js and dumbbells.js at e4a68a94.
import Foundation

/// Bench settings saved by the equipment screen.
public enum BenchKind: String, Codable, Sendable {
    /// An adjustable bench is available.
    case adjustable
    /// Only a flat bench is available.
    case flat
    /// No bench is available.
    case none
}

/// Saved gym profile. A missing accessory version represents a pre-accessories profile.
public struct EquipmentProfile: Codable, Equatable, Sendable {
    /// Saved profile id, or an empty id for synthetic home overrides.
    public var id: String
    /// Saved gym name or the localized home override label.
    public var name: String
    /// Coarse equipment checklist as last saved.
    public var equipment: [String]
    /// Refined machine-kind ids, in picker order.
    public var machines: [String]?
    /// User-defined kit available at this gym.
    public var kit: [String]?
    /// Accessory migration version at last save.
    public var accV: Int?
    /// Whether the user has explicitly ruled out dumbbells.
    public var noDumbbells: Bool?
    /// Bench setting for the home equipment override.
    public var bench: String?

    /// Loads partial legacy profiles and ignores malformed machine ids from backups.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func string(_ key: CodingKeys) -> String? { try? values.decode(String.self, forKey: key) }
        func names(_ key: CodingKeys) -> [String]? {
            guard let values = try? values.decode([JSONValue].self, forKey: key) else { return nil }
            return values.compactMap { value in
                if case .string(let name) = value { return name }
                return nil
            }
        }
        id = string(.id) ?? ""
        name = string(.name) ?? ""
        equipment = names(.equipment) ?? []
        machines = names(.machines)
        if let raw = try? values.decode([JSONValue].self, forKey: .kit) {
            kit = raw.map { $0.equipmentKitName }
        }
        accV = try? values.decode(Int.self, forKey: .accV)
        noDumbbells = try? values.decode(Bool.self, forKey: .noDumbbells)
        bench = string(.bench)
    }

    /// Constructs a profile. Set accV to nil when importing an unversioned profile.
    public init(
        id: String, name: String = "", equipment: [String] = [], machines: [String]? = nil,
        kit: [String]? = nil, accV: Int? = 3
    ) {
        self.id = id
        self.name = name
        self.equipment = equipment
        self.machines = machines
        self.kit = kit
        self.accV = accV
    }
}

/// Profile selection, home bench and dumbbell overrides.
public struct EquipmentSettings: Sendable {
    /// Whether the saved profile should filter exercise choices.
    public var filtersEnabled: Bool
    /// Saved gym profiles.
    public var profiles: [EquipmentProfile]
    /// Identifier of the selected saved profile.
    public var activeID: String?
    /// Bench setting for the home equipment override.
    public var bench: BenchKind
    /// Whether the user has explicitly ruled out dumbbells.
    public var noDumbbells: Bool

    /// Constructs settings; the default leaves the library unfiltered.
    public init(
        filtersEnabled: Bool = false, profiles: [EquipmentProfile] = [], activeID: String? = nil,
        bench: BenchKind = .adjustable, noDumbbells: Bool = false
    ) {
        self.filtersEnabled = filtersEnabled
        self.profiles = profiles
        self.activeID = activeID
        self.bench = bench
        self.noDumbbells = noDumbbells
    }
    fileprivate var selected: EquipmentProfile? { filtersEnabled ? profiles.first { $0.id == activeID } : nil }
}

/// Equipment compatibility for built-in movements, user-defined kit and migrated profiles.
public struct Equipment: Sendable {
    /// Machine taxonomy for this equipment index.
    public let machineKinds: MachineKinds
    /// Complete ranked equipment vocabulary followed by accessories.
    public var all: [String] { machineKinds.allEquipment }
    /// Additional equipment requirements inferred from exercise names.
    public static let accessories = ["bench", "adjustable bench", "pull-up bar"]
    /// Accessory schema written by newly created profiles.
    public static let accessoryVersion = 3

    /// Loads the equipment and machine taxonomy.
    public init() throws { machineKinds = try MachineKinds() }

    /// Reads extra requirements from the English exercise name and the catalogue's explicit needs.
    public static func accessories(of exercise: ExerciseMovement) -> [String] {
        let n = exercise.name.lowercased()
        guard !n.isEmpty, !["leverage machine", "sled machine", "assisted"].contains(exercise.equipment) else {
            return []
        }
        let exempt =
            #"push[- ]?ups?\b|pushups?\b|plank|pushdown|push press|jump|against (the |a )?wall|on (a )?box|chair|smith bar|suspender|stability ball|step[- ]?up|treadmill|walk|run\b|sprint|bike|cycl"#
        let tilt = n.matchesPlanner(#"\bincline\b|\bdecline\b"#) && !n.matchesPlanner(exempt)
        var result: [String] = []
        if n.matchesPlanner(#"\bbench\b"#) || tilt { result.append("bench") }
        if tilt { result.append("adjustable bench") }
        if n.matchesPlanner(#"pull-up|pull up|chin-up|\bchin\b|hanging|dead hang|muscle-up|muscle up"#) {
            result.append("pull-up bar")
        }
        for a in exercise.needs where accessories.contains(a) && !result.contains(a) { result.append(a) }
        return result
    }

    /// Returns the bench enabled by an equipment checklist.
    public static func bench(in equipment: [String]) -> BenchKind {
        guard equipment.contains("bench") else { return .none }
        return equipment.contains("adjustable bench") ? .adjustable : .flat
    }

    /// Replaces only the two bench accessories.
    public static func withBench(_ equipment: [String], _ kind: BenchKind) -> [String] {
        let rest = equipment.filter { $0 != "bench" && $0 != "adjustable bench" }
        switch kind {
        case .none: return rest
        case .flat: return rest + ["bench"]
        case .adjustable: return rest + ["bench", "adjustable bench"]
        }
    }

    /// Reads a legacy profile as if accessories present before its last save were still selected.
    public static func profileEquipment(_ profile: EquipmentProfile?) -> [String] {
        guard let profile else { return [] }
        guard profile.accV != accessoryVersion else { return profile.equipment }
        let version = profile.accV ?? 0
        var result = profile.equipment
        if version < 1 { result += accessories }
        if version < 2 && result.contains("roller") { result.append("massage ball") }
        if version < 3 && result.contains("bench") { result.append("adjustable bench") }
        var seen = Set<String>()
        return result.filter { seen.insert($0).inserted }
    }

    /// Reads the bench from the selected profile or the home setting.
    public func benchKind(of settings: EquipmentSettings) -> BenchKind {
        settings.selected.map { Self.bench(in: Self.profileEquipment($0)) } ?? settings.bench
    }

    /// Returns a saved profile or the synthetic profile implied by home equipment overrides.
    public func activeProfile(_ settings: EquipmentSettings, language: ExerciseLanguage = .english) -> EquipmentProfile?
    {
        if let selected = settings.selected { return selected }
        guard settings.noDumbbells || settings.bench != .adjustable else { return nil }
        let name: (String, String)
        switch (settings.noDumbbells, settings.bench) {
        case (true, .adjustable): name = ("Everything but dumbbells", "Todo menos mancuernas")
        case (false, .flat): name = ("Everything, flat bench only", "Todo, solo banco plano")
        case (false, .none): name = ("Everything but a bench", "Todo menos un banco")
        default: name = ("Your equipment", "Tu equipo")
        }
        let kit = all.filter { !(settings.noDumbbells && $0 == "dumbbell") }
        var result = EquipmentProfile(
            id: "", name: language == .spanish ? name.1 : name.0,
            equipment: Self.withBench(kit, settings.bench))
        if settings.noDumbbells { result.noDumbbells = true }
        if settings.bench != .adjustable { result.bench = settings.bench.rawValue }
        return result
    }

    /// Tests a movement against a bare equipment list and optional machine refinement.
    public func available(_ exercise: ExerciseMovement, equipment: [String], machines: [String] = []) -> Bool {
        if !machines.isEmpty, let kind = machineKinds.kind(of: exercise) {
            if kind != "none" && !machines.contains(kind) { return false }
        } else if !exercise.equipment.isEmpty, exercise.equipment != "body weight" {
            if !all.contains(exercise.equipment) { return true }
            if !equipment.contains(exercise.equipment) { return false }
        }
        return Self.accessories(of: exercise).allSatisfy(equipment.contains)
    }

    /// Applies the effective profile, the direct dumbbell override, and custom kit together.
    public func available(_ exercise: ExerciseMovement, settings: EquipmentSettings) -> Bool {
        guard let profile = activeProfile(settings) else { return true }
        if settings.noDumbbells && exercise.equipment == "dumbbell" { return false }
        if !profile.id.isEmpty && !Self.kitAvailable(profile: profile.kit ?? [], needed: exercise.kit) { return false }
        return available(
            exercise, equipment: Self.profileEquipment(profile),
            machines: machineKinds.profileMachines(profile.machines ?? []))
    }

    /// Normalizes user kit tags, preserving the first spelling and the upstream UTF-16 length limit.
    public static func cleanKit(_ names: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for raw in names {
            let trimmed = raw.replacingOccurrences(of: #"[\x00-\x1f\x7f\s]+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = String(decoding: trimmed.utf16.prefix(30), as: UTF16.self)
            if !name.isEmpty && seen.insert(name.lowercased()).inserted { result.append(name) }
            if result.count == 24 { break }
        }
        return result
    }

    /// Requires every normalized tag regardless of capitalization.
    public static func kitAvailable(profile: [String], needed: [String]) -> Bool {
        Set(cleanKit(needed).map { $0.lowercased() }).isSubset(of: cleanKit(profile).map { $0.lowercased() })
    }

    /// Lists tags in use across profiles and custom movements.
    public static func knownKit(profiles: [EquipmentProfile], exercises: [ExerciseMovement]) -> [String] {
        let names = profiles.flatMap { cleanKit($0.kit ?? []) } + exercises.flatMap { cleanKit($0.kit) }
        return cleanKit(Array(names.prefix(200)))
    }

    /// Creates an empty, current-version gym profile with an injectable fresh identifier.
    public static func newProfile(_ name: String, makeID: () -> String = { "eq" + UUID().uuidString })
        -> EquipmentProfile
    {
        EquipmentProfile(id: makeID(), name: name)
    }
}

extension JSONValue {
    fileprivate var equipmentKitName: String {
        switch self {
        case .string(let name): return name
        case .number(let number):
            return Int(exactly: number).map(String.init) ?? String(number)
        case .bool(let value): return value ? "true" : "false"
        case .array(let values): return values.map(\.equipmentKitName).joined(separator: ",")
        case .object: return "[object Object]"
        case .null: return ""
        }
    }
}

extension String {
    func matchesPlanner(_ pattern: String) -> Bool {
        range(of: pattern, options: .regularExpression) != nil
    }
}
