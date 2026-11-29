// SPDX-License-Identifier: AGPL-3.0-only
// Name normalisation adapted from openGym frontend/src/lib/import-csv.js (SYN, FILLER, wordsOf, keyOf, matchExercise)
// at e4a68a94. Deliberate deviations: plural folding and Spanish filler words; no "contains every word" step (on a
// 200-move roster it picks wrong neighbours); a scored spelling-distance step instead; "weighted" is significant.
import Foundation
import OpenGymCore

private let synonymPatterns: [(String, String)] = [
    (#"\bbb\b"#, "barbell"), (#"\bdb\b"#, "dumbbell"), (#"\bkb\b"#, "kettlebell"),
    (#"\bohp\b"#, "overhead press"), (#"\bbw\b"#, "body weight"), (#"\bbodyweight\b"#, "body weight"),
    (#"\bsmith machine\b"#, "smith"), (#"\bmachine plates\b"#, "lever"), (#"\bmachine\b"#, "lever"),
    (#"\bez bar\b"#, "ez barbell"), (#"\bezbar\b"#, "ez barbell"), (#"\bplate loaded\b"#, "lever"),
    (#"\bpull ?ups?\b"#, "pull up"), (#"\bchin ?ups?\b"#, "chin up"), (#"\bpush ?ups?\b"#, "push up"),
    (#"\bsit ?ups?\b"#, "sit up"), (#"\bpull ?downs?\b"#, "pulldown"), (#"\bpush ?downs?\b"#, "pushdown"),
    (#"\bpress ?downs?\b"#, "pushdown"), (#"\bskull ?crushers?\b"#, "skullcrusher"),
    (#"\bdumbell\b"#, "dumbbell"), (#"\bflyes\b"#, "fly"), (#"\bflye\b"#, "fly"), (#"\bflys\b"#, "fly"),
    (#"\bmaquina smith\b"#, "smith"), (#"\bmultipower\b"#, "smith"),
]

private let synonyms: [(NSRegularExpression, String)] = synonymPatterns.map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

private let fillerWords: Set<String> = [
    "the", "a", "an", "with", "and", "on", "of", "in", "to", "v", "variation", "version", "pulley",
    "de", "del", "con", "en", "la", "el", "los", "las", "al", "y",
]

/// Equipment words: a fuzzy match must agree on these exactly.
private let equipmentWords: Set<String> = [
    "barbell", "dumbbell", "kettlebell", "cable", "band", "lever", "smith", "sled", "ez", "trap", "landmine",
    "body", "assisted", "suspension", "suspender", "roller", "wheel", "plate", "sandbag", "medicine", "ball", "bosu",
    "barra", "mancuerna", "polea", "banda", "elastica", "maquina", "pesa", "rusa", "weighted",
]

/// Lower-cased, accent-folded, punctuation-free words with shorthand expanded, filler dropped and plurals folded.
func exerciseWords(_ name: String) -> [String] {
    var k = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        .lowercased()
    k = String(k.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : " " })
    k = k.split(separator: " ").joined(separator: " ")
    for (re, to) in synonyms {
        k = re.stringByReplacingMatches(in: k, range: NSRange(k.startIndex..., in: k), withTemplate: to)
    }
    return k.split(separator: " ").map(String.init).filter { !fillerWords.contains($0) }.map(singular)
}

/// Folds an English or Spanish plural: "curls" → "curl", "triceps" → "tricep", "mancuernas" → "mancuerna".
/// Applied to both sides of every comparison, so an imperfect stem is harmless.
private func singular(_ w: String) -> String {
    guard w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us") else { return w }
    return String(w.dropLast())
}

/// The order-free key two names share when they mean the same words.
func exerciseKey(_ name: String) -> String { exerciseWords(name).sorted().joined(separator: " ") }

/// Matches Strong / Hevy exercise names to BARKBELL's 200-move catalogue.
///
/// Order: the curated alias table (by key, so word order and bracket placement do not matter); names that must stay
/// unmatched; an exact normalised match against every English and Spanish catalogue name; a conservative fuzzy match
/// (normalised Levenshtein similarity ≥ `fuzzyThreshold`, the same equipment words, and a clear lead over the next
/// different exercise). Anything else is unmatched and kept by its original name.
public struct ExerciseMatcher: Sendable {
    /// Minimum similarity for a fuzzy match. Chosen so one-letter typos in names of 10+ letters pass and different
    /// exercises do not ("Leg Curl" vs "Leg Press" score 0.67).
    public static let fuzzyThreshold = 0.88
    private let aliases: [String: String]
    private let neverMatch: Set<String>
    private let names: [(key: String, id: String, equipment: Set<String>, words: Set<String>)]
    private let exact: [String: String]
    private let catalogueIDs: Set<String>

    /// Builds the indexes from the shipped catalogue and alias table.
    public init(catalogue: ExerciseCatalogue) {
        let ids = Set(catalogue.exercises.map(\.id))
        catalogueIDs = ids
        var a: [String: String] = [:]
        for (name, id) in ImportAliases.table where ids.contains(id) {
            let key = exerciseKey(name)
            if a[key] == nil { a[key] = id }
        }
        aliases = a
        neverMatch = Set(ImportAliases.neverMatch.map(exerciseKey))
        var list: [(String, String, Set<String>, Set<String>)] = []
        var listed = Set<String>()
        var e: [String: String] = [:]
        func add(_ key: String, _ id: String) {
            guard listed.insert(id + "|" + key).inserted else { return }
            let words = Set(key.split(separator: " ").map(String.init))
            list.append((key, id, words.intersection(equipmentWords), words))
        }
        // Roster order decides ties between duplicate names (e.g. two "lever chest press" entries).
        for exercise in catalogue.exercises {
            for name in [exercise.movement.name, exercise.english.name, exercise.spanish.name] {
                let key = exerciseKey(name)
                if e[key] == nil { e[key] = exercise.id }
                add(key, exercise.id)
            }
        }
        for (key, id) in a { add(key, id) }
        exact = e
        names = list
    }

    /// Resolves one exercise name.
    public func match(_ name: String) -> ExerciseMatch {
        let words = exerciseWords(name)
        guard !words.isEmpty else { return ExerciseMatch(catalogueID: nil, kind: .unmatched, score: 0) }
        let key = words.sorted().joined(separator: " ")
        if let id = aliases[key] { return ExerciseMatch(catalogueID: id, kind: .alias, score: 1) }
        if neverMatch.contains(key) { return ExerciseMatch(catalogueID: nil, kind: .unmatched, score: 0) }
        if let id = exact[key] { return ExerciseMatch(catalogueID: id, kind: .exact, score: 1) }
        let equipment = Set(words).intersection(equipmentWords)
        var bestByID: [String: (score: Double, equipment: Set<String>)] = [:]
        let movement = Set(words).subtracting(equipmentWords)
        for candidate in names {
            // Only names that share a movement word can be a misspelling of each other.
            guard !movement.isDisjoint(with: candidate.words) else { continue }
            let score = similarity(key, candidate.key)
            if score > (bestByID[candidate.id]?.score ?? -1) { bestByID[candidate.id] = (score, candidate.equipment) }
        }
        let ranked = bestByID.sorted { $0.value.score == $1.value.score ? $0.key < $1.key : $0.value.score > $1.value.score }
        guard let top = ranked.first else { return ExerciseMatch(catalogueID: nil, kind: .unmatched, score: 0) }
        let runnerUp = ranked.count > 1 ? ranked[1].value.score : 0
        if top.value.score >= Self.fuzzyThreshold, top.value.score - runnerUp >= 0.04, top.value.equipment == equipment {
            return ExerciseMatch(catalogueID: top.key, kind: .fuzzy, score: top.value.score)
        }
        return ExerciseMatch(catalogueID: nil, kind: .unmatched, score: top.value.score)
    }

    /// True when `id` is a shipped catalogue id.
    public func isCatalogue(_ id: String) -> Bool { catalogueIDs.contains(id) }
}

/// 1 − Levenshtein distance / longer length, over characters of the two keys.
func similarity(_ a: String, _ b: String) -> Double {
    let x = Array(a.utf8), y = Array(b.utf8)
    if x.isEmpty || y.isEmpty { return x == y ? 1 : 0 }
    if abs(x.count - y.count) > max(x.count, y.count) / 4 + 1 { return 0 }
    var previous = Array(0...y.count), current = [Int](repeating: 0, count: y.count + 1)
    for i in 1...x.count {
        current[0] = i
        for j in 1...y.count {
            current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
        }
        swap(&previous, &current)
    }
    return 1 - Double(previous[y.count]) / Double(max(x.count, y.count))
}
