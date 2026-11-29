// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib/bw-load.js, bodyweight.js and weigh-ins.js @ e4a68a94
import Foundation

/// Bodyweight volume estimates and selection of the weigh-in nearest a session.
public enum BodyweightLoad {
    /// A movement's supported fraction of body weight and the direction of its logged load.
    public struct Contribution: Codable, Equatable, Sendable {
        /// Fraction of body weight moved on each rep.
        public let share: Double
        /// Assistance takes the logged weight off the body.
        public let assisted: Bool

        /// Effective load per rep, expressed in the logged weight's unit. Without a weigh-in the logged load stands.
        public func load(bodyweight: Mass, logged: Mass) -> Mass {
            let body = bodyweight.value(in: logged.unit)
            let external = logged.value(in: logged.unit)
            guard body > 0 else { return logged }
            return Mass(assisted ? max(0, body * share - external) : body * share + external, unit: logged.unit)
        }
    }

    /// Whether a stored profile explicitly enables bodyweight volume.
    public static func enabled(in profile: JSONValue) -> Bool { profile["volumeBodyweight"] == true }

    /// Classifies a lift by its canonical English name and equipment.
    public static func contribution(for exercise: ExerciseMovement, assisted override: Bool? = nil) -> Contribution? {
        guard exercise.bodyPart != "cardio" else { return nil }
        let assisted = override ?? exercise.loadAssisted
        let name =
            assisted
            ? exercise.name.replacingOccurrences(
                of: #"\bassist(ed)?\b"#, with: "",
                options: [.regularExpression, .caseInsensitive]) : exercise.name
        let skip =
            #"stretch|form check|scapular|\bhold\b|\bassist(ed)?\b|\bbench\b|\bfloor\b|\bwall\b|reverse (push|dip)|handstand|\bpike\b"#
        guard assisted || ["body weight", "weighted", "suspension trainer", "rope"].contains(exercise.equipment),
            !name.loadMatches(skip)
        else { return nil }
        let patterns: [(String, Double)] = [
            (#"\b(pull[- ]?ups?|chin[- ]?ups?|muscle[- ]?ups?)\b"#, 1), (#"\bdips?\b"#, 1),
            (#"push[- ]?ups?.*\bknees?\b|\bknees?\b.*push[- ]?ups?"#, 0.49),
            (#"\bincline\b.*push[- ]?ups?"#, 0.41), (#"\bdecline\b.*push[- ]?ups?"#, 0.74), (#"push[- ]?ups?"#, 0.64),
        ]
        guard let share = patterns.first(where: { name.loadMatches($0.0) })?.1 else { return nil }
        return Contribution(share: share, assisted: assisted)
    }

    /// Sorted weigh-ins for repeated session lookups. Invalid weights and missing days are ignored.
    public struct Timeline: Sendable {
        private struct Point: Sendable { let time, weight: Double }
        private let points: [Point]
        private let calendar: Calendar
        /// Unit carried by all weights in this profile.
        public let unit: MassUnit

        /// Imports daily records (`d`, `w`, optional `t` or `ins`). Date-only records use local noon.
        public init(records: [JSONValue], unit: MassUnit, timeZone: TimeZone = .current) {
            self.unit = unit
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            self.calendar = calendar
            points = records.compactMap { row -> Point? in
                guard let w = row["w"]?.loadNumber, w > 0, case .string(let day) = row["d"], !day.isEmpty else {
                    return nil
                }
                let t = row["t"]?.loadNumber ?? 0
                var time = Self.at(day, "12:00", calendar)
                if case .array(let readings) = row["ins"] {
                    let times = readings.compactMap { r -> String? in
                        guard let id = r["id"], id != .null, r["w"]?.loadNumber == w,
                            case .string(let raw) = r["at"]
                        else { return nil }
                        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let match = trimmed.range(of: #"^[0-9]{1,2}:[0-9]{2}"#, options: .regularExpression)
                        else { return nil }
                        let pieces = trimmed[match].split(separator: ":").compactMap { Int($0) }
                        guard pieces.count == 2, pieces[0] < 24, pieces[1] < 60 else { return nil }
                        return String(format: "%02d:%02d", pieces[0], pieces[1])
                    }
                    if let first = times.min() { time = Self.at(day, first, calendar) }
                } else if t > 0 {
                    let d = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: t / 1000))
                    if String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0) == day { time = t }
                }
                return Point(time: time, weight: w)
            }.sorted { $0.time < $1.time }
        }
        private static func at(_ day: String, _ time: String, _ calendar: Calendar) -> Double {
            let date = day.split(separator: "-").compactMap { Int($0) }
            let clock = time.split(separator: ":").compactMap { Int($0) }
            guard date.count == 3, clock.count == 2 else { return .nan }
            let parts = DateComponents(year: date[0], month: date[1], day: date[2], hour: clock[0], minute: clock[1])
            return (calendar.date(from: parts)?.timeIntervalSince1970 ?? .nan) * 1000
        }

        /// Session check-in first, then the closest reading to the start or local noon. Ties go to the earlier reading.
        public func weight(checkIn: Mass? = nil, start: Date? = nil, day: String? = nil) -> Mass {
            if let own = checkIn?.value(in: unit), own > 0 { return Mass(own, unit: unit) }
            guard let last = points.last else { return Mass(0, unit: unit) }
            let at = start.map { $0.timeIntervalSince1970 * 1000 } ?? Self.at(day ?? "", "12:00", calendar)
            guard at.isFinite else { return Mass(last.weight, unit: unit) }
            var lo = 0
            var hi = points.count - 1
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                if points[mid].time < at { lo = mid + 1 } else { hi = mid }
            }
            let priorIsCloser = lo > 0 && at - points[lo - 1].time <= points[lo].time - at
            return Mass(points[priorIsCloser ? lo - 1 : lo].weight, unit: unit)
        }
    }
}

extension BodyweightLoad {
    /// Sums one exercise's completed work in weight × reps. Pass the session weigh-in when counting body weight.
    /// Side sets, drops and the logged dumbbell convention are applied to their individual loads.
    public static func volume(
        entry: JSONValue, exercise: ExerciseMovement, bodyweight: Mass?,
        unit: MassUnit, includeWarmups: Bool = false
    ) -> Double {
        let target = entry["target"] ?? [:]
        let dbLoad = target["dbLoad"]?["mode"] ?? target["dbLoad"]
        let singleBell = target["side"] == true || exercise.name.loadMatches(#"\b(one|single)[- ]?(arm|hand|handed)\b"#)
        let factor = dbLoad == "each" && !singleBell ? 2.0 : 1.0
        let body = bodyweight?.value(in: unit) ?? 0
        let contribution = body > 0 ? contribution(for: exercise) : nil
        func mapLoad(_ row: JSONValue, _ transform: (Double) -> Double) -> JSONValue {
            guard case .object(var fields) = row else { return row }
            if WorkoutModel.isSideSet(row), case .object(let sides) = fields["sides"] {
                fields["sides"] = .object(sides.mapValues { mapLoad($0, transform) })
            } else {
                fields["w"] = .number(transform(fields["w"]?.loadNumber ?? 0))
                if case .array(let drops) = fields["drops"] {
                    fields["drops"] = .array(
                        drops.map { drop in
                            var d = drop.cvObject
                            d["w"] = .number(transform(drop["w"]?.loadNumber ?? 0))
                            return .object(d)
                        })
                }
            }
            return .object(fields)
        }
        return entry.cvRows("sets").reduce(0) { sum, row in
            if !includeWarmups && WorkoutModel.phaseForSet(row) == "warmup" { return sum }
            let logged = WorkoutModel.completedVolumeOf(row) * factor
            guard let c = contribution, WorkoutModel.modeForSet(row, target: target) == "reps" else {
                return sum + logged
            }
            let own = body * c.share
            if c.assisted { return sum + WorkoutModel.completedVolumeOf(mapLoad(row) { max(0, own - $0) }) }
            return sum + (logged + WorkoutModel.completedVolumeOf(mapLoad(row) { _ in own }))
        }
    }
}
