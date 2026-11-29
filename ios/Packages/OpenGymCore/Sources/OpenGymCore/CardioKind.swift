// SPDX-License-Identifier: AGPL-3.0-only
// Port of openGym cardio-kind.js at e4a68a94.
import Foundation

/// The machine or activity used to classify a logged cardio exercise.
public enum CardioKind: String, Codable, Sendable, CaseIterable {
    case swim, elliptical, stairs, rope, ski, row, ride, hike, walk, run

    // ECMAScript uses ASCII word boundaries even in a multilingual exercise name.
    private static let asciiBoundary = "(?:(?<=[A-Za-z0-9_])(?![A-Za-z0-9_])|(?<![A-Za-z0-9_])(?=[A-Za-z0-9_]))"
    private static let rules: [(NSRegularExpression, CardioKind)] = [
        (#"swim|schwimm|natation|nata[cç]|nuoto|p[lł]ywan"#, CardioKind.swim),
        (#"elliptic|cross.?trainer|wave machine|ellittic|el[ií]ptic"#, CardioKind.elliptical),
        (#"stair|step.?mill|stepper|treppe|escalier|escada|escalera"#, CardioKind.stairs),
        (#"jump.?rope|skip.?rope|skipping|seilspring|springseil|corde [aà] sauter|comba|corda"#, CardioKind.rope),
        (#"ski.?erg|\bski(ing|en)?\b|langlauf|skifahr"#, CardioKind.ski),
        (#"\brow(ing|er)?\b|rudern|ruder|aviron|remo\b|vogatore"#, CardioKind.row),
        (
            #"aquabike|bike|bicycl|cycl|\bspin|ergometer|velo|v[ée]lo|\brad(fahren)?\b|hometrainer|bici|cicl"#,
            CardioKind.ride
        ),
        (#"hike|hiking|wander|randonn|trekking|senderismo|escursion"#, CardioKind.hike),
        (#"walk|gehen|spazier|\bmarche\b|caminhada|caminar|camminat"#, CardioKind.walk),
        (
            #"treadmill|\brun\b|runn|\bjog|sprint|trot|laufen|laufband|joggen|course|corrida|correr|corsa|\bbieg"#,
            CardioKind.run
        ),
    ].map { (try! NSRegularExpression(pattern: $0.0.replacingOccurrences(of: #"\b"#, with: asciiBoundary)), $0.1) }
    private static let drill = try! NSRegularExpression(
        pattern:
            #"high knee|butt kick|in place|on spot|on the spot|place jog|quick feet|against wall|wheel run|push to run|run and |shuffle|ski step|wind sprint"#
    )
    private static let machines: [String: CardioKind] = [
        "stationary bike": .ride, "elliptical machine": .elliptical, "stepmill machine": .stairs,
        "skierg machine": .ski, "upper body ergometer": .ride,
    ]

    /// Classifies the English catalogue name or a custom exercise, using equipment as fallback.
    public static func classify(name: String?, equipment: String? = nil) -> Self? {
        let name = name?.lowercased() ?? ""
        let range = NSRange(name.startIndex..., in: name)
        for (pattern, kind) in rules where pattern.firstMatch(in: name, range: range) != nil {
            if [.run, .walk, .ski].contains(kind), drill.firstMatch(in: name, range: range) != nil { return nil }
            return kind
        }
        return machines[equipment?.lowercased() ?? ""]
    }

    /// Initial speed stored in km/h. An mph display starts on its own round machine setting.
    public static func startSpeed(name: String?, equipment: String? = nil, unit: String = "kmh") -> Double {
        guard !(name ?? "").lowercased().contains("aqua") else { return 8 }
        let speeds: (Double, Double)
        switch classify(name: name, equipment: equipment) {
        case .walk, .hike: speeds = (5, 3)
        case .ride: speeds = (20, 12)
        case .swim: speeds = (3, 2)
        default: return 8
        }
        return unit == "mph" ? (speeds.1 * 1.609344 * 100).rounded() / 100 : speeds.0
    }
}
