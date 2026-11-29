// SPDX-License-Identifier: AGPL-3.0-only
import ActivityKit
import Foundation

/// Shared wire format of the local rest activity. Dates advance without foreground ticks.
struct BarkbellRestAttributes: ActivityAttributes {
    struct Caption: Codable, Hashable {
        let before, token, after: String
        init(_ line: String) {
            for name in ["seconds", "overtime"] {
                if let range = line.range(of: "{\(name)}") {
                    before = String(line[..<range.lowerBound])
                    token = name
                    after = String(line[range.upperBound...])
                    return
                }
            }
            before = line
            token = ""
            after = ""
        }
    }
    struct ContentState: Codable, Hashable {
        var start: Date
        var deadline: Date
        var overtime: Bool
        var nearEnd: Bool
        var coach: String
        var language: String
        var restLine: String
        var lateLine: String
        var runningCaption: Caption?
        var overdueCaption: Caption?
        /// The intensity tier (`chill`, `drill`, `savage`). On `chill` an over-run rest is drawn yellow "Rest is over"
        /// like the in-app rest bar, not red OVERTIME. Optional so activities started by an older build still decode.
        var tier: String? = nil

        /// The gentle tier's over-run look applies.
        var gentle: Bool { tier == "chill" }
    }
    let workoutID: UUID
}
