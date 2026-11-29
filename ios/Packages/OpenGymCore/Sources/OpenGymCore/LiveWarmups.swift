// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib/history.js (insertWarmupRow, rerampWarmups and liveReramp) @ e4a68a94

extension WarmupRamp {
    /// Set fields used to seed a manually inserted or legacy warm-up.
    public enum LoggingMode: String, CaseIterable, Sendable {
        /// Weight and repetitions.
        case reps
        /// A hold measured in seconds.
        case time
        /// Duration in minutes, speed and optional machine settings.
        case cardio
        /// Distance in metres, optionally loaded.
        case distance
    }

    private static func nextLoad(from: Double, toward work: Mass, grid: LoadGrid, base: Mass?, assisted: Bool) -> Double
    {
        let unit = work.unit
        let target = work.value(in: work.unit)
        guard target > 0 else { return 0 }
        if assisted {
            let top = from > 0 ? from : 2 * target
            guard top > target else { return target }
            let x = target + (top - target) / 2
            if case .step(let step) = grid {
                let s = step?.value(in: unit) ?? 2.5
                return max(target, jsRound((x / s - 1e-9).rounded(.up) * s * 1000) / 1000)
            }
            return x
        }
        guard target > from else { return target }
        let x = Mass(from + (target - from) / 2, unit: unit)
        let rung: Double
        switch grid {
        case .plates, .custom, .owned: rung = grid.dropLoad(at: x)!.value(in: unit)
        case .step: rung = grid.snapDown(x).value(in: unit)
        }
        return min(target, max(0, base?.value(in: unit) ?? 0, rung))
    }

    /// Inserts one warm-up immediately before the first work row. Assisted machines ramp toward less help.
    public static func inserting(
        in session: [JSONValue], mode: LoggingMode, slot: JSONValue, unit: MassUnit,
        grid: LoadGrid, base: Mass? = nil, assisted: Bool = false
    ) -> [JSONValue] {
        let index = session.firstIndex { !isWarm($0) } ?? session.endIndex
        let previous = session[..<index].last
        let first = session[index...].first
        let seed = previous ?? first
        let target = first == nil ? slot["weight"]?.loadNumber : first?["w"]?.loadNumber
        var row: [String: JSONValue] = ["phase": "warmup", "warmup": true, "done": false]
        if mode != .cardio {
            row["w"] = .number(
                nextLoad(
                    from: previous?["w"]?.loadNumber ?? 0, toward: Mass(target ?? 0, unit: unit),
                    grid: grid, base: base, assisted: assisted))
        }
        func inherited(_ key: String, fallback: JSONValue) -> JSONValue? {
            if let seed { return seed[key] }
            return slot[key]?.cvTruthy == true ? slot[key] : fallback
        }
        switch mode {
        case .reps:
            if let repsSource = first ?? previous { row["r"] = repsSource["r"] } else { row["r"] = slot["reps"] }
        case .time: row["sec"] = inherited("sec", fallback: 45)
        case .distance: row["m"] = inherited("m", fallback: 20)
        case .cardio:
            row["min"] = inherited("min", fallback: 20)
            row["speed"] = inherited("speed", fallback: 8)
            let settings = CardioSettings(incline: seed?["incline"]?.loadNumber, level: seed?["level"]?.loadNumber)
                .carried
            row["incline"] = settings.incline.map(JSONValue.number)
            row["level"] = settings.level.map(JSONValue.number)
        }
        var result = session
        let split = mode == .reps && slot["side"]?.cvTruthy == true
        result.insert(split ? WorkoutModel.makeSideSet(.object(row)) : .object(row), at: index)
        return result
    }

    /// Re-aims open warm-ups after the first working load changes. Live edits also preserve a manually edited or partly logged row.
    public static func reramp(
        _ session: [JSONValue], unit: MassUnit, grid: LoadGrid, base: Mass? = nil,
        assisted: Bool = false, live: Bool = true
    ) -> [JSONValue] {
        guard let first = session.firstIndex(where: { !isWarm($0) }), first > 0,
            let target = session[first]["w"]?.loadNumber, target > 0
        else { return session }
        let work = Mass(target, unit: unit)
        var result = session
        var previous = 0.0
        for i in 0..<first {
            let row = session[i]
            if row["done"]?.cvTruthy == true || (live && (WorkoutModel.hasCompletedWork(row) || row["edited"] == true))
            {
                previous = row["w"]?.loadNumber ?? 0
                continue
            }
            if WarmupRung.isMarked(row) && !assisted {
                let pct = row["wb"] == true ? nil : row["wp"]?.loadNumber
                previous = WarmupRung(percent: pct, reps: 0).weight(work: work, grid: grid, base: base).value(in: unit)
            } else {
                previous = nextLoad(from: previous, toward: work, grid: grid, base: base, assisted: assisted)
            }
            var fields = row.cvObject
            fields["w"] = .number(previous)
            if WorkoutModel.isSideSet(row) {
                fields["sides"] = .object(
                    row["sides"]!.cvObject.mapValues { side in
                        var s = side.cvObject
                        s["w"] = .number(previous)
                        return .object(s)
                    })
                result[i] = WorkoutModel.syncSideAggregate(.object(fields))
            } else {
                result[i] = .object(fields)
            }
        }
        return result
    }
}
