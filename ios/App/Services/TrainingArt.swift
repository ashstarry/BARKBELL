// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

/// Resolves canonical production artwork and preserves a visual fallback for older workout IDs.
enum TrainingArt {
    private static let slugs: [String: String] = {
        guard let url = Bundle.main.url(forResource: "ExerciseArt", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()
    static func slug(for exerciseID: String) -> String? { slugs[exerciseID] }

    static func exercise(_ id: String) -> Image {
        let legacy = ["3593": "Squat", "1060": "HipThrust", "0025": "Bench", "0047": "Incline"]
        return resolved([slugs[id].map { "ex_" + $0 }, legacy[id]], symbol: "figure.strengthtraining.traditional")
    }
    static func coach(_ who: String, _ state: String) -> Image {
        let id = who.lowercased()
        return resolved(["coach_" + id + "_" + state, "coach_" + id + "_idle", id.capitalized], symbol: "person.crop.square.fill")
    }
    /// Normalized head bounds in the approved square coach art, including the cap or hair and chin.
    static func headBounds(_ who: String, _ state: String) -> CGRect {
        let box: (CGFloat,CGFloat,CGFloat,CGFloat)
        switch (who.lowercased(),state) {
        case ("mack","shout"): box = (0.34,0,0.37,0.49)
        case ("mack","care"): box = (0.30,0,0.38,0.44)
        case ("mack","proud"): box = (0.27,0,0.43,0.49)
        case ("roxie","shout"): box = (0.08,0,0.58,0.51)
        case ("roxie","care"): box = (0.19,0,0.52,0.47)
        case ("roxie","proud"): box = (0.04,0,0.55,0.57)
        case ("rocco","shout"): box = (0.28,0,0.46,0.48)
        case ("rocco","care"): box = (0.25,0,0.41,0.46)
        case ("rocco","proud"): box = (0.25,0.15,0.43,0.43)
        case ("vera","shout"): box = (0.27,0.01,0.43,0.40)
        case ("vera","care"): box = (0.29,0,0.37,0.43)
        case ("vera","proud"): box = (0.29,0,0.38,0.42)
        default: box = (0.18,0,0.64,0.56)
        }
        return CGRect(x: box.0,y: box.1,width: box.2,height: box.3)
    }

    static func gear(_ slug: String) -> Image {
        resolved([slug.hasPrefix("gear_") ? slug : "gear_" + slug], symbol: "dumbbell.fill")
    }
    static func asset(_ name: String) -> Image {
        resolved(name == "Opening" ? ["splash_four_coaches", name] : [name], symbol: name.contains("gym") ? "building.2.fill" : "figure.strengthtraining.traditional")
    }

    private static func resolved(_ names: [String?], symbol: String) -> Image {
        for name in names.compactMap({ $0 }) where UIImage(named: name) != nil { return Image(name).resizable() }
        return Image(systemName: symbol).resizable()
    }
}
