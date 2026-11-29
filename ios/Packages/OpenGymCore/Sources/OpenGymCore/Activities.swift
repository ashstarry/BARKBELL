// SPDX-License-Identifier: AGPL-3.0-only
// Direct-use adapter for openGym activities.js at e4a68a94.
import Foundation

/// Isolated reader, importer and aggregator for sports performed outside the gym.
public final class Activities {
    let script: ScriptModule
    /// Opens an isolated activity engine.
    public init() throws { script = try ScriptModule(resource: "activities") }

    /// Cleans a stored activity, returning null for a removed or unusable entry.
    public func read(_ entry: JSONValue) throws -> JSONValue { try script.call("readActivity", [entry]) }
    /// Lists valid activities, newest day first.
    public func all(in profile: JSONValue) throws -> [JSONValue] { try script.call("activitiesOf", [profile]).cvArray }
    /// Lists activities on one ISO local calendar day.
    public func on(_ day: String, in profile: JSONValue) throws -> [JSONValue] {
        try script.call("activitiesOn", [profile, .string(day)]).cvArray
    }
    /// Days with recorded sports.
    public func days(in profile: JSONValue) throws -> Set<String> {
        Set(try script.call("activityDays", [profile]).cvArray.compactMap(\.cvText))
    }
    /// Whether the user opted to count sports toward the legacy streak.
    public func countsStreak(in profile: JSONValue) throws -> Bool {
        try script.call("activityCountsStreak", [profile]) == true
    }
    /// Adds, replaces or tombstones an ID in the activity map, using an injected timestamp.
    public func replacing(_ map: JSONValue, id: String, activity: JSONValue?, now: Double) throws -> JSONValue {
        try script.call("withActivity", [map, .string(id), activity ?? .null, .number(now)])
    }
    /// User title or the default activity label.
    public func name(_ activity: JSONValue, translate: (String) -> String = { $0 }) throws -> String {
        if let title = activity["title"]?.cvText, !title.isEmpty { return title }
        return try translate(script.call("activityName", [activity]).cvText ?? "")
    }
    /// Formats recorded minutes and the original distance with the default English formatter.
    public func line(_ activity: JSONValue) throws -> String {
        try script.call("formattedActivityLine", [activity]).cvText ?? ""
    }

    /// The record's title, minutes and optional distance, formatted by the caller.
    public func line(
        _ activity: JSONValue, translate: (String, JSONValue?) -> String = { template, value in
            guard template == "{0} min" else { return template }
            guard case .number(let minutes) = value else { return "" }
            return minutes.formatted(.number.locale(Locale(identifier: "en_US")).grouping(.never).precision(.fractionLength(0...12))) + " min"
        },
        distance: (Double) -> String = {
            "\($0.formatted(.number.locale(Locale(identifier: "en_US")).grouping(.never))) km"
        }
    ) throws -> String {
        guard activity.cvTruthy else { return "" }
        var parts = [try name(activity, translate: { translate($0, nil) }), translate("{0} min", activity["min"])]
        if let km = activity["km"], km.cvTruthy { parts.append(distance(km.cvNumber)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    /// Per-sport minutes, distance, sessions and days over an inclusive local date range.
    public func totals(in profile: JSONValue, from: String, to: String) throws -> JSONValue {
        try script.call("activityTotals", [profile, .string(from), .string(to)])
    }
    /// Time-stamped per-muscle set equivalents accepted by the recovery engine.
    public func stimuli(in profile: JSONValue, now: Double, window: Double = 30 * 86_400_000) throws -> [JSONValue] {
        try script.call("activityStimuli", [profile, .number(now), .number(window)]).cvArray
    }
    /// Identifies records written to the health store by the upstream app.
    public func isOwnRecord(_ record: JSONValue) throws -> Bool { try script.call("isOwnRecord", [record]) == true }
    /// Stable health-store identity, shared by repeated imports of the same workout.
    public func healthID(_ record: JSONValue, source: String) throws -> String {
        try script.call("healthActivityId", [record, .string(source)]).cvText ?? ""
    }
    /// Converts an eligible health record to an activity, checking duration, source and workout overlap.
    public func fromHealth(_ record: JSONValue, profile: JSONValue, source: String, now: Double) throws -> JSONValue {
        try script.call("activityFromHealth", [record, profile, .string(source), .number(now)])
    }
    /// Merges health records and returns the new profile and newly added IDs. Tombstones survive reimports.
    public func mergeHealth(_ records: [JSONValue], into profile: inout JSONValue, source: String, now: Double) throws
        -> [String]
    {
        let out = try script.call(
            "mergeHealthActivities", [profile, .array(records), ["src": .string(source), "now": .number(now)]])
        profile = out["state"] ?? profile
        return out.cvRows("added").compactMap(\.cvText)
    }
    /// Classifies an outdoor or sport name, excluding indoor gym equipment.
    public func sport(name: String) throws -> String? { try script.call("sportOfName", [.string(name)]).cvText }
    /// Translates an Apple Health workout activity type to the upstream sport code.
    public func sport(healthType: String) throws -> String {
        try script.call("hkSportName", [.string(healthType)]).cvText ?? "other"
    }
    /// Reads supported sports from Apple Health export.xml.
    public func fromHealthExport(_ xml: String) throws -> [JSONValue] {
        try script.call("activitiesFromHealthExport", [.string(xml)]).cvArray
    }
    /// Separates sport-only imported workouts from strength workouts, resolving exercise IDs with the supplied names.
    public func split(_ workouts: [JSONValue], names: [String: String]) throws -> JSONValue {
        try script.call("splitSportWorkouts", [.array(workouts), .object(names.mapValues(JSONValue.string))])
    }
    /// Adds imported sessions only once and returns the number added.
    public func mergeImported(_ list: [JSONValue], into profile: inout JSONValue, now: Double) throws -> Int {
        let out = try script.call("mergeImportedActivities", [profile, .array(list), .number(now)])
        profile = out["state"] ?? profile
        return Int(out.cvNum("added"))
    }
}
