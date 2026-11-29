// SPDX-License-Identifier: AGPL-3.0-only
// Native timing and Live Activity port of openGym circuit.js, commit e4a68a94.
import Foundation

/// Drift-free circuit clocks for app, widgets and Live Activities. Times are epoch milliseconds.
/// Run snapshots and steps retain the upstream fields so an interrupted run resumes from storage.
public enum CircuitClock {
    /// Initializes a run from a validated circuit config. The widget can start the clock from a saved plan.
    public static func start(
        cleanConfig: JSONValue, stations: [JSONValue], indices: [Int], workoutID: JSONValue? = nil,
        group: JSONValue? = nil, roundRest: Double = 0, now: Double
    ) -> JSONValue {
        var config = cleanConfig.cvObject
        if roundRest > 0 { config["roundRest"] = .number(cvRound(roundRest)) }
        return [
            "v": 1, "wid": workoutID ?? .null, "sg": group ?? .null,
            "unit": .array(indices.map { .number(Double($0)) }), "cfg": .object(config),
            "stations": .array(stations), "i": 0, "at": .number(now), "startedAt": .number(now),
            "paused": .null, "capEndsAt": .null, "split": .null, "log": [], "ended": .null, "adj": [:],
        ]
    }
    /// Fixed step count including preparation. AMRAP runs indefinitely until their cap.
    public static func count(config c: JSONValue, stations n: Int) -> Double {
        guard c.cvTruthy, n > 0 else { return 0 }
        let rounds = c.cvNum("rounds")
        let stations = Double(n)
        switch c["mode"] {
        case "amrap": return .infinity
        case "emom": return 1 + c.cvNum("count")
        case "circuit":
            let gaps = c.cvNum("gap") > 0 ? rounds * (stations - 1) : 0
            let rests = c.cvNum("roundRest") > 0 ? max(0, rounds - 1) : 0
            return 1 + rounds * stations + gaps + rests
        default:
            let rests = c.cvNum("rest") > 0 ? rounds * stations - 1 : 0
            return 1 + (c["program"] == "runwalk" ? 1 : 0) + rounds * stations + rests
        }
    }

    /// Step at a zero-based position, carrying the station, round, duration and applicable flags.
    public static func step(config c: JSONValue, stations: [JSONValue], index: Int) -> JSONValue {
        let n = stations.count
        guard n > 0, index >= 0, Double(index) < count(config: c, stations: n) else { return .null }
        func make(
            _ kind: String, _ station: Int, _ round: Int, _ seconds: JSONValue?, _ flags: [String: JSONValue] = [:]
        ) -> JSONValue {
            JSONValue.object([
                "k": .string(kind), "m": .number(Double(station)), "r": .number(Double(round)), "sec": seconds ?? .null,
            ]).cvWith(flags)
        }
        func own(_ m: Int) -> JSONValue? {
            stations[m]["mode"] == "time" && stations[m].cvNum("sec") > 0 ? stations[m]["sec"] : nil
        }
        if index == 0 { return make("prep", 0, 0, 10) }
        var j = index - 1
        switch c["mode"] {
        case "amrap": return make("work", j % n, j / n, own(j % n))
        case "emom": return make("work", j % n, j / n, c["every"], ["emom": true])
        case "circuit":
            let gap = c.cvNum("gap") > 0
            let perRound = n + (gap ? n - 1 : 0)
            let block = perRound + (c.cvNum("roundRest") > 0 ? 1 : 0)
            let r = j / block
            let p = j % block
            if p == perRound { return make("rest", 0, r + 1, c["roundRest"], ["round": true]) }
            if !gap { return make("work", p, r, own(p)) }
            return p.isMultiple(of: 2) ? make("work", p / 2, r, own(p / 2)) : make("rest", (p + 1) / 2, r, c["gap"])
        default:
            if c["program"] == "runwalk" {
                if j == 0 { return make("rest", 0, 0, 300, ["warm": true]) }
                j -= 1
            }
            if c.cvNum("rest") > 0 {
                let w = j / 2
                if j.isMultiple(of: 2) { return make("work", w % n, w / n, c["work"]) }
                let next = w + 1
                let round = next.isMultiple(of: n)
                return make(
                    "rest", next % n, next / n, round && c.cvNum("roundRest") > 0 ? c["roundRest"] : c["rest"],
                    ["round": .bool(round)])
            }
            return make("work", j % n, j / n, c["work"])
        }
    }

    /// Current step from a persisted run.
    public static func step(_ run: JSONValue) -> JSONValue {
        step(config: run["cfg"] ?? .null, stations: run.cvRows("stations"), index: run.cvInt("i"))
    }
    /// Absolute end of a fixed step.
    public static func endsAt(_ run: JSONValue) -> Double? {
        step(run).cvOptional("sec").map { run.cvNum("at") + $0.cvNumber * 1000 }
    }
    /// Remaining whole seconds. Paused runs stay on the pause timestamp.
    public static func left(_ run: JSONValue, now: Double) -> Double? {
        let t = run.cvOptional("paused")?.cvNumber ?? now
        guard let end = endsAt(run) ?? (run.cvFlag("capEndsAt") ? run.cvNum("capEndsAt") : nil) else { return nil }
        return max(0, ceil((end - t) / 1000))
    }
    /// Elapsed work seconds after preparation, excluding pauses.
    public static func elapsed(_ run: JSONValue, now: Double) -> Double {
        guard let from = run.cvOptional("workFrom") else { return 0 }
        return max(0, floor(((run.cvOptional("paused")?.cvNumber ?? now) - from.cvNumber) / 1000))
    }
    /// Data displayed by the system timer, with kind, end, total seconds, remaining seconds and pause state.
    public static func clock(_ run: JSONValue, now: Double) -> JSONValue {
        guard run.cvTruthy, !run.cvFlag("ended") else { return .null }
        let s = step(run)
        guard s.cvTruthy, let end = endsAt(run) ?? (run.cvFlag("capEndsAt") ? run.cvNum("capEndsAt") : nil) else {
            return .null
        }
        let rest = s["k"] != "work" || (s.cvFlag("emom") && run.cvFlag("split"))
        return [
            "kind": .string(rest ? "rest" : "hold"), "endsAt": .number(end),
            "total": s.cvOptional("sec") ?? run["cfg"]?["cap"] ?? .null,
            "left": .number(max(1, left(run, now: now) ?? 0)), "paused": .bool(run.cvOptional("paused") != nil),
        ]
    }
    /// The next work step after the given index.
    public static func nextWork(config: JSONValue, stations: [JSONValue], after index: Int) -> JSONValue {
        for i in (index + 1)..<(index + 4 + stations.count * 2) {
            let s = step(config: config, stations: stations, index: i)
            if s == .null || s["k"] == "work" { return s }
        }
        return .null
    }
    /// Seconds in the planned workout after preparation, or nil when a station is open-ended.
    public static func plannedLength(config: JSONValue, stations: [JSONValue]) -> Double? {
        guard config.cvTruthy else { return nil }
        if config["mode"] == "amrap" { return config["cap"]?.cvNumber }
        let limit = count(config: config, stations: stations.count)
        var total = 0.0
        var i = 1
        while Double(i) < limit {
            guard let sec = step(config: config, stations: stations, index: i).cvOptional("sec") else { return nil }
            total += sec.cvNumber
            i += 1
        }
        return total
    }
    /// The station as adjusted on the current run.
    public static func station(_ run: JSONValue, index: Int) -> JSONValue {
        let list = run.cvRows("stations")
        guard list.indices.contains(index) else { return .null }
        var row = list[index].cvObject
        for key in ["reps", "w"] { if let value = run["adj"]?[String(index)]?.cvOptional(key) { row[key] = value } }
        return .object(row)
    }

    /// Advance the run clock or respond to a user control. Each transition returns a run and ordered logging events.
    public enum Action: String, Sendable { case tick, done, skip, pause, resume, stop }
    /// Progresses all elapsed steps at their original deadlines, including AMRAP and EMOM boundaries.
    public static func advance(_ previous: JSONValue, action: Action, now: Double) -> JSONValue {
        func result(_ run: JSONValue, _ events: [JSONValue]) -> JSONValue { ["run": run, "events": .array(events)] }
        if action == .resume {
            guard let p = previous.cvOptional("paused") else { return result(previous, []) }
            let d = max(0, now - p.cvNumber)
            var r = previous.cvObject
            for key in ["at", "split", "capEndsAt", "workFrom", "startedAt"] {
                if let n = previous.cvOptional(key) { r[key] = .number(n.cvNumber + d) }
            }
            r["paused"] = .null
            return result(.object(r), [])
        }
        guard previous.cvTruthy, !previous.cvFlag("ended"), action == .stop || previous.cvOptional("paused") == nil
        else { return result(previous, []) }
        let t = action == .stop ? (previous.cvOptional("paused")?.cvNumber ?? now) : now
        var r = previous.cvObject
        if action == .stop { r["paused"] = .null }
        var events = [JSONValue]()
        func begin(_ i: Int, at: Double) {
            let s = step(config: r["cfg"] ?? .null, stations: r["stations"]?.cvArray ?? [], index: i)
            let at = JSONValue.number(at)
            if s == .null {
                r["ended"] = "done"
                r["endedAt"] = at
                events.append(["type": "end", "reason": "done", "at": at])
                return
            }
            r["i"] = .number(Double(i))
            r["at"] = at
            r["split"] = .null
            if s["k"] != "prep", (r["workFrom"] ?? .null) == .null { r["workFrom"] = at }
            if r["cfg"]?["mode"] == "amrap", s["k"] == "work", (r["capEndsAt"] ?? .null) == .null {
                r["capEndsAt"] = .number(at.cvNumber + (r["cfg"]?.cvNum("cap") ?? 0) * 1000)
            }
            events.append(["type": "step", "step": s, "i": .number(Double(i)), "at": at])
        }
        func close(at: Double, skipped: Bool = false) {
            let run = JSONValue.object(r)
            let s = step(run)
            guard s["k"] == "work" else { return }
            let log = run.cvRows("log")
            let split = s.cvFlag("emom") && run.cvFlag("split")
            if split && log.last?["i"] == run["i"] { return }
            let to = split ? run.cvNum("split") : at
            let station = station(run, index: s.cvInt("m"))
            var entry: [String: JSONValue] = [
                "i": run["i"] ?? 0, "m": s["m"] ?? 0, "r": s["r"] ?? 0, "from": run["at"] ?? 0, "to": .number(to),
                "reps": station.cvFlag("reps") ? station["reps"]! : 0,
            ]
            if station.cvFlag("w") { entry["w"] = station["w"] }
            if skipped { entry["skipped"] = true }
            r["log"] = .array(log + [.object(entry)])
            entry["type"] = skipped ? "skip" : "work"
            entry["sec"] = .number(max(1, cvRound((to - run.cvNum("at")) / 1000)))
            events.append(.object(entry))
        }
        for _ in 0..<2000 {
            let run = JSONValue.object(r)
            if run.cvFlag("ended") { break }
            let end = endsAt(run)
            if let cap = run.cvOptional("capEndsAt")?.cvNumber, t >= cap, end == nil || cap <= end! {
                let s = step(run)
                r["ended"] = "cap"
                r["endedAt"] = .number(cap)
                r["partial"] = s["k"] == "work" ? ["m": s["m"]!, "r": s["r"]!] : .null
                events.append(["type": "end", "reason": "cap", "at": .number(cap)])
                break
            }
            guard let end, t >= end else { break }
            close(at: end)
            begin(run.cvInt("i") + 1, at: end)
        }
        let run = JSONValue.object(r)
        let s = step(run)
        if action == .pause { r["paused"] = .number(t) }
        if !run.cvFlag("ended") {
            switch action {
            case .done where s["k"] == "work" && s.cvFlag("emom"):
                if !run.cvFlag("split") {
                    r["split"] = .number(t)
                    close(at: t)
                    events.append(["type": "split", "i": run["i"]!, "at": .number(t)])
                }
            case .done, .skip:
                close(at: t, skipped: action == .skip && !(s.cvFlag("emom") && run.cvFlag("split")))
                begin(run.cvInt("i") + 1, at: t)
            case .stop:
                r["ended"] = "stopped"
                r["endedAt"] = .number(t)
                r["partial"] = s["k"] == "work" && !s.cvFlag("emom") ? ["m": s["m"]!, "r": s["r"]!] : .null
                if s.cvFlag("emom") && run.cvFlag("split") { close(at: t) }
                events.append(["type": "end", "reason": "stopped", "at": .number(t)])
            default: break
            }
        }
        return result(.object(r), events)
    }

    /// Schedules fixed boundaries until an open station, cap, end or requested limit. The caller localizes cue titles.
    public static func lockCues(
        _ run: JSONValue, limit: Int = 16, title: (_ step: JSONValue?, _ stationID: String?) -> String
    ) -> JSONValue {
        guard run.cvTruthy, !run.cvFlag("ended"), run.cvOptional("paused") == nil else { return .null }
        let cap = run.cvFlag("capEndsAt") ? run.cvNum("capEndsAt") : nil
        let end = endsAt(run)
        if let cap, end == nil || cap <= end! {
            return ["at": .number(cap), "title": .string(title(nil, nil)), "cues": []]
        }
        guard let end else { return .null }
        let cfg = run["cfg"] ?? .null
        let stations = run.cvRows("stations")
        var i = run.cvInt("i") + 1
        var t = end
        var cues = [JSONValue]()
        func titleAt(_ i: Int) -> String {
            let s = step(config: cfg, stations: stations, index: i)
            return s == .null ? title(nil, nil) : title(s, stations[s.cvInt("m")]["id"]?.cvText)
        }
        let first = titleAt(i)
        while cues.count < limit {
            let s = step(config: cfg, stations: stations, index: i)
            guard let sec = s.cvOptional("sec") else { break }
            let next = t + sec.cvNumber * 1000
            if let cap, next >= cap {
                cues.append(["dt": .number(cap - end), "title": .string(title(nil, nil))])
                break
            }
            i += 1
            cues.append(["dt": .number(next - end), "title": .string(titleAt(i))])
            t = next
        }
        return ["at": .number(end), "title": .string(first), "cues": .array(cues)]
    }
}
