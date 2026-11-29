// SPDX-License-Identifier: AGPL-3.0-only
// Column vocabulary adapted from openGym frontend/src/lib/import-csv.js (COLUMNS, mapHeader, detectSource) at e4a68a94.
import Foundation
import OpenGymCore

/// The fields a Strong or Hevy row can carry.
enum ImportField: String, CaseIterable {
    case date, startTime, endTime, workoutNo, workoutName, duration, durationSeconds
    case exercise, setOrder, setType, weight, weightKg, weightLb, weightUnit, reps
    case distance, distanceKm, distanceMetres, distanceMiles, distanceUnit, seconds
    case notes, workoutNotes, rpe, superset
}

/// Header cell normalisation: lower case, accents folded, `#` read as "no", punctuation as spaces.
func normalizeHeader(_ cell: String) -> String {
    let folded = cell.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        .lowercased().replacingOccurrences(of: "#", with: " no ")
    var out = ""
    var space = false
    for scalar in folded.unicodeScalars {
        if CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII {
            if space && !out.isEmpty { out.append(" ") }
            out.unicodeScalars.append(scalar); space = false
        } else { space = true }
    }
    return out
}

/// Header names per field. Specific names first; the first field to claim a column wins.
/// English names are verified against real exports (see handoff/IMPORT-001.REPORT.md). Spanish names are a reasoned
/// guess: Hevy's help centre says Strong files must be exported in English for Hevy to read them, which implies localised
/// headers exist, but no Spanish Strong file was found.
// DECISION: accept likely Spanish Strong headers; unverified, they only widen what is recognised.
private let columnNames: [(ImportField, [String], language: String)] = [
    (.exercise, ["exercise name", "exercise title", "exercise"], "en"),
    (.exercise, ["nombre del ejercicio", "ejercicio"], "es"),
    (.workoutNo, ["workout no"], "en"),
    (.workoutNo, ["entrenamiento no", "no de entrenamiento"], "es"),
    (.date, ["date"], "en"),
    (.date, ["fecha"], "es"),
    (.startTime, ["start time"], "en"),
    (.endTime, ["end time"], "en"),
    (.workoutName, ["workout name", "title"], "en"),
    (.workoutName, ["nombre del entrenamiento", "entrenamiento"], "es"),
    (.durationSeconds, ["duration sec", "duration secs", "duration seconds", "workout duration sec"], "en"),
    (.durationSeconds, ["duracion seg", "duracion s", "duracion segundos"], "es"),
    (.duration, ["duration", "workout duration"], "en"),
    (.duration, ["duracion", "duracion del entrenamiento"], "es"),
    (.setOrder, ["set order", "set index"], "en"),
    (.setOrder, ["orden de la serie", "orden de serie", "serie"], "es"),
    (.setType, ["set type"], "en"),
    (.setType, ["tipo de serie"], "es"),
    (.weightKg, ["weight kg", "kg"], "en"),
    (.weightKg, ["peso kg"], "es"),
    (.weightLb, ["weight lbs", "weight lb", "lbs", "lb"], "en"),
    (.weightLb, ["peso lbs", "peso lb"], "es"),
    (.weightUnit, ["weight unit"], "en"),
    (.weightUnit, ["unidad de peso"], "es"),
    (.weight, ["weight"], "en"),
    (.weight, ["peso"], "es"),
    (.reps, ["reps", "repetitions"], "en"),
    (.reps, ["repeticiones", "reps"], "es"),
    (.distanceKm, ["distance km", "km"], "en"),
    (.distanceKm, ["distancia km"], "es"),
    (.distanceMetres, ["distance meters", "distance metres", "distance m"], "en"),
    (.distanceMetres, ["distancia metros", "distancia m"], "es"),
    (.distanceMiles, ["distance miles", "distance mi", "mi"], "en"),
    (.distanceMiles, ["distancia millas", "distancia mi"], "es"),
    (.distanceUnit, ["distance unit"], "en"),
    (.distanceUnit, ["unidad de distancia"], "es"),
    (.distance, ["distance"], "en"),
    (.distance, ["distancia"], "es"),
    // Hevy's `duration_seconds` is the set's own time; Strong's `Seconds` too.
    (.seconds, ["seconds"], "en"),
    (.seconds, ["segundos"], "es"),
    // The session's note before the per-set one: Strong writes "Notes" and "Workout Notes"; Hevy calls it description.
    (.workoutNotes, ["workout notes", "description"], "en"),
    (.workoutNotes, ["notas del entrenamiento"], "es"),
    (.notes, ["notes", "exercise notes", "note"], "en"),
    (.notes, ["notas", "nota"], "es"),
    (.rpe, ["rpe"], "en"),
    (.superset, ["superset id"], "en"),
]

/// A header mapped to fields.
struct HeaderMap {
    var columns: [ImportField: Int] = [:]
    var language = "en"
    subscript(_ field: ImportField) -> Int? { columns[field] }
    func has(_ field: ImportField) -> Bool { columns[field] != nil }
}

func mapHeader(_ cells: [String], hevy: Bool) -> HeaderMap {
    var map = HeaderMap()
    var spanish = 0, english = 0
    for (index, cell) in cells.enumerated() {
        var name = normalizeHeader(cell)
        // Hevy names `duration_seconds` per set; everywhere else that header is the workout's length.
        if hevy && name == "duration seconds" { name = "seconds" }
        for (field, names, language) in columnNames where map.columns[field] == nil && names.contains(name) {
            map.columns[field] = index
            if language == "es" { spanish += 1 } else { english += 1 }
            break
        }
    }
    map.language = spanish > english ? "es" : "en"
    return map
}

/// Header-only recognition of the source, layout, separator and units.
public enum ImportDetector {
    /// Recognises a Strong or Hevy export from its first record.
    /// - Parameters:
    ///   - header: the header cells.
    ///   - separator: the separator the reader used.
    ///   - assumedWeightUnit: used only when the file does not state its unit (Strong's older export); pass the
    ///     profile's unit. The summary flags the assumption so the screen can offer a one-tap switch.
    /// - Throws: `ImportError.unrecognizedHeader` for anything else.
    public static func detect(header: [String], separator: Character, assumedWeightUnit: MassUnit) throws -> ImportFormat {
        let names = Set(header.map(normalizeHeader))
        let isHevy = names.contains("exercise title") && names.contains("start time")
            && (names.contains("set index") || names.contains("set type"))
        let map = mapHeader(header, hevy: isHevy)
        if isHevy {
            let lb = map.has(.weightLb) && !map.has(.weightKg)
            let miles = map.has(.distanceMiles) && !map.has(.distanceKm)
            return ImportFormat(source: .hevy, layout: .hevy, separator: separator, headerLanguage: "en",
                                weightUnit: lb ? .lb : .kg, weightUnitAssumed: false,
                                metresPerDistanceUnit: miles ? 1609.344 : 1000, distanceUnitAssumed: false)
        }
        guard map.has(.exercise), map.has(.setOrder), map.has(.date) else {
            throw ImportError.unrecognizedHeader(header)
        }
        // The 2016-era export names its columns by unit ("lb", "mi"); that is still the older layout.
        let unitInName = names.contains { ["weight kg", "weight lb", "weight lbs", "peso kg", "peso lb", "peso lbs"].contains($0) }
        let newer = map.has(.workoutNo) || map.has(.durationSeconds) || unitInName || map.has(.distanceMetres)
            || separator == ";"
        let unit: MassUnit? = map.has(.weightKg) ? .kg : map.has(.weightLb) ? .lb : nil
        let distance: Double? = map.has(.distanceMetres) ? 1 : map.has(.distanceKm) ? 1000 : map.has(.distanceMiles) ? 1609.344 : nil
        let assumed = unit ?? assumedWeightUnit
        return ImportFormat(source: .strong, layout: newer ? .strongNew : .strongOld, separator: separator,
                            headerLanguage: map.language, weightUnit: assumed, weightUnitAssumed: unit == nil,
                            // DECISION: Strong's older export writes distance in the user's unit: km with kg, miles with lb.
                            metresPerDistanceUnit: distance ?? (assumed == .lb ? 1609.344 : 1000),
                            distanceUnitAssumed: distance == nil)
    }
}
