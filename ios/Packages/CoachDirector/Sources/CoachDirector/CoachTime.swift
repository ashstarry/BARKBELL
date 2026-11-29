// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Time substitutions are identical in English and Spanish. Timer minutes do not wrap at an hour.
public enum CoachTime {
    public static func render(token: String, value: Double) -> String? {
        guard value.isFinite, value >= 0, value < Double(Int.max) else { return nil }
        let n = Int(value)
        switch token {
        case "seconds", "overtime": return String(format: "%d:%02d", n / 60, n % 60)
        case "sleep":
            if n < 60 { return "\(n)m" }
            return n % 60 == 0 ? "\(n / 60)h" : "\(n / 60)h \(n % 60)m"
        default: return nil
        }
    }
}
