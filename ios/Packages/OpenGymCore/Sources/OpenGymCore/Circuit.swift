// SPDX-License-Identifier: AGPL-3.0-only
// Direct-use data and program adapter for openGym circuit.js, commit e4a68a94.
import Foundation

/// Circuit configuration, logging and progression. The running clock lives in native CircuitClock.
public final class Circuit {
    let script: ScriptModule
    /// Creates an isolated circuit configuration engine.
    public init() throws { script = try ScriptModule(resource: "circuit") }
    /// Clamps a serialized config to the applicable mode's limits.
    public func clean(_ config: JSONValue) throws -> JSONValue { try script.call("cleanCircuit", [config]) }
    /// Default config for a mode, including Tabata and the run/walk ladder.
    public func defaults(mode: String) throws -> JSONValue { try script.call("defaultCircuit", [.string(mode)]) }
    /// Finds the group's config in routine entries or their session targets.
    public func config(in entries: [JSONValue], indices: [Int], onTarget: Bool = false) throws -> JSONValue {
        try script.call(
            "circuitOf", [.array(entries), .array(indices.map { .number(Double($0)) }), ["onTarget": .bool(onTarget)]])
    }
    /// Sets the circuit on each member of a superset group.
    public func setConfig(_ config: JSONValue?, group: String, entries: [JSONValue]) throws -> [JSONValue] {
        try script.call("setCircuit", [.array(entries), .string(group), config ?? .null]).cvArray
    }
    /// Remembers original sets and superset metadata before changing routine type.
    public func rememberRegular(_ entries: [JSONValue]) throws -> [JSONValue] {
        try script.call("rememberRegular", [.array(entries)]).cvArray
    }
    /// Restores remembered rows and removes temporary circuit group assignments.
    public func restoreRegular(_ entries: [JSONValue]) throws -> [JSONValue] {
        try script.call("restoreRegular", [.array(entries)]).cvArray
    }
    /// Number of logging rows to allocate for each station.
    public func roundsPerStation(config: JSONValue, stations: Int) throws -> Int {
        Int(try script.call("roundsPerStation", [config, .number(Double(stations))]).cvNumber)
    }
    /// Extracts station targets from the next unlogged working rows, optionally resolving legacy modes.
    public func stations(entries: [JSONValue], indices: [Int], modeOf: ((JSONValue) -> String)? = nil) throws
        -> [JSONValue]
    {
        let rows = try script.call("stationsOf", [.array(entries), .array(indices.map { .number(Double($0)) })]).cvArray
        guard let modeOf else { return rows }
        return rows.map { row in
            let i = row.cvInt("idx")
            let entry = entries.indices.contains(i) ? entries[i] : .null
            return row.cvWith(["mode": .string(modeOf((entry["target"] ?? [:]).cvWith(["id": entry["id"] ?? .null])))])
        }
    }
    /// Initializes a persistable run with preparation starting at the supplied time.
    public func start(
        config: JSONValue, stations: [JSONValue], indices: [Int], workoutID: JSONValue? = nil, group: JSONValue? = nil,
        roundRest: Double = 0, now: Double
    ) throws -> JSONValue {
        CircuitClock.start(
            cleanConfig: try clean(config), stations: stations, indices: indices, workoutID: workoutID,
            group: group, roundRest: roundRest, now: now)
    }
    /// Logs one station's work into its round, extending rows when necessary.
    public func logStation(entries: [JSONValue], station: JSONValue, round: Int, work: JSONValue) throws -> [JSONValue]
    {
        try script.call("logStation", [.array(entries), station, .number(Double(round)), work]).cvArray
    }
    /// Removes unfinished working rows on completion.
    public func trimUnlogged(entries: [JSONValue], indices: [Int]) throws -> [JSONValue] {
        try script.call("trimUnlogged", [.array(entries), .array(indices.map { .number(Double($0)) })]).cvArray
    }
    /// Builds a saved score with complete rounds, partial reps and split times.
    public func result(_ run: JSONValue, partialReps: Int = 0, name: String = "") throws -> JSONValue {
        try script.call("runResult", [run, ["partialReps": .number(Double(partialReps)), "name": .string(name)]])
    }
    /// Indicates whether a run reached its planned end.
    public func finishedAsPlanned(_ result: JSONValue) -> Bool { result["ended"] == "done" }
    /// Advances eligible run/walk progress after completed sessions.
    public func nextProgram(config: JSONValue, result: JSONValue) throws -> JSONValue {
        try script.call("nextProgram", [config, result])
    }
    /// Produces an idempotent progression change for the routine that originated the run.
    public func programAdvance(config: JSONValue, result: JSONValue, routineID: JSONValue?) throws -> JSONValue {
        try script.call("programAdvance", [config, result, routineID ?? .null])
    }
    /// Applies eligible changes to their originating routine and returns the change count.
    public func applyAdvances(routines: inout [JSONValue], circuits: [JSONValue]) throws -> Int {
        let out = try script.call("applyProgramAdvances", [.array(routines), .array(circuits)])
        routines = out.cvRows("routines")
        return out.cvInt("count")
    }
    /// Strips transient advances from a workout before saving it.
    public func withoutAdvances(_ circuits: [JSONValue]) throws -> [JSONValue] {
        try script.call("withoutAdvances", [.array(circuits)]).cvArray
    }
    /// Previous score for the same exercises and mode.
    public func previousResult(workouts: [JSONValue], result: JSONValue, excluding workoutID: JSONValue? = nil) throws
        -> JSONValue
    {
        try script.call("previousResult", [.array(workouts), result, workoutID ?? .null])
    }
    /// Compares scores by completed rounds, reps or round time.
    public func compare(_ result: JSONValue, previous: JSONValue) throws -> JSONValue {
        try script.call("compareResult", [result, previous])
    }
    /// Suggested changes for unloaded rep and timed stations whose targets were met.
    public func suggestions(run: JSONValue, entries: [JSONValue]) throws -> [JSONValue] {
        try script.call("stationSuggestions", [run, .array(entries)]).cvArray
    }
}
