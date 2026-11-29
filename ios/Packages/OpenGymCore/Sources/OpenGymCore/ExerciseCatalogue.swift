// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym catalogue/exercises, catalogue/i18n/es.json and exercises.js at e4a68a94.
import Foundation

/// Languages available in the bundled exercise library.
public enum ExerciseLanguage: String, Codable, Sendable {
    /// US English.
    case english = "en-US"
    /// Spanish.
    case spanish = "es"
}

/// A display label with both shipped translations.
public struct ExerciseLabel: Codable, Equatable, Sendable {
    /// English display label.
    public let en: String
    /// Spanish display label.
    public let es: String

    /// Returns the label in the requested language.
    public func text(_ language: ExerciseLanguage) -> String { language == .spanish ? es : en }
}

/// Localized text for the library, workout picker and exercise detail screen.
public struct ExerciseText: Codable, Equatable, Sendable {
    /// Localized exercise name.
    public let name: String
    /// Localized body region.
    public let bodyPart: String
    /// Localized equipment label.
    public let equipment: String
    /// Localized target muscle.
    public let target: String
    /// Supporting muscle names in the requested language.
    public let secondaryMuscles: [String]
    /// Ordered exercise instructions in this language.
    public let instructions: [String]
}

/// Language-independent exercise metadata used by equipment filters and planning.
/// `mainMuscle` is the planning index's mg value, which can differ from the catalogue target.
public struct ExerciseMovement: Codable, Equatable, Sendable, Identifiable {
    /// Stable identifier, including any leading zeroes.
    public var id: String
    /// English name used by the equipment and movement matchers.
    public var name: String
    /// Body region associated with the exercise.
    public var bodyPart: String
    /// Equipment classification used by the catalogue.
    public var equipment: String
    /// Primary target named in the exercise catalogue.
    public var target: String
    /// Main muscle named by the upstream planning index.
    public var mainMuscle: String
    /// Exercise category used by the related-movement picker.
    public var category: String
    /// Ordered supporting muscles.
    public var secondaryMuscles: [String]
    /// Required accessories stored explicitly in the catalogue.
    public var needs: [String]
    /// User-defined equipment tags.
    public var kit: [String]
    /// Refined machine identifier when the catalogue provides one.
    public var machineKind: String?
    /// Whether the movement is user-defined.
    public var custom: Bool

    /// Constructs an imported or custom exercise without requiring localized display copy.
    public init(
        id: String, name: String = "", bodyPart: String = "", equipment: String = "",
        target: String = "", mainMuscle: String = "", category: String = "",
        secondaryMuscles: [String] = [], needs: [String] = [], kit: [String] = [],
        machineKind: String? = nil, custom: Bool = false
    ) {
        self.id = id
        self.name = name
        self.bodyPart = bodyPart
        self.equipment = equipment
        self.target = target
        self.mainMuscle = mainMuscle
        self.category = category
        self.secondaryMuscles = secondaryMuscles
        self.needs = needs
        self.kit = kit
        self.machineKind = machineKind
        self.custom = custom
    }
}

/// One of the 215 illustrated movements. The stable upstream id is never parsed as an integer.
public struct CatalogueExercise: Codable, Equatable, Sendable, Identifiable {
    /// Language-independent metadata used in planning and filtering.
    public let movement: ExerciseMovement
    /// Attribution marker from the upstream text record (e.g. exercisedb).
    public let textSource: String
    /// English exercise text.
    public let english: ExerciseText
    /// Spanish exercise text.
    public let spanish: ExerciseText
    /// Stable identifier, including any leading zeroes.
    public var id: String { movement.id }

    /// Returns localized names, metadata and step-by-step instructions.
    public func text(_ language: ExerciseLanguage) -> ExerciseText {
        language == .spanish ? spanish : english
    }
}

/// Read-only roster, in the founder-approved order, with indexed lookup by exercise id.
public struct ExerciseCatalogue: Sendable {
    /// Number of illustrated movements shipped: the founder-approved 200 plus 15 common lifts added in TASK-015.
    public static let rosterSize = 215
    /// Illustrated entries in approved roster order.
    public let exercises: [CatalogueExercise]
    private let byID: [String: CatalogueExercise]

    /// Loads and validates the compact text-only resource shipped with the package.
    public init() throws {
        let entries: [CatalogueExercise] = try plannerResource("ExerciseCatalogue")
        guard entries.count == Self.rosterSize, Set(entries.map(\.id)).count == entries.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        exercises = entries
        byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    }

    /// Looks up a zero-preserving id, returning nil for exercises outside the shipped roster.
    public subscript(id: String) -> CatalogueExercise? { byID[id] }
}

func plannerResource<T: Decodable>(_ name: String) throws -> T {
    guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
        throw CocoaError(.fileNoSuchFile)
    }
    return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}
