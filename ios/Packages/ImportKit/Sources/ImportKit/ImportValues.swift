// SPDX-License-Identifier: AGPL-3.0-only
// Adapted from openGym frontend/src/lib/import-csv.js (num, effortNum, MON, monthOf, parseWhen, calendarDay, toMinutes)
// at e4a68a94.
import Foundation

/// A number cell. Accepts a decimal comma ("12,5"), surrounding spaces and an empty cell (nil).
/// Rejects NaN, infinity and words ("eighty"): `.bad`.
enum CellNumber: Equatable {
    case empty, value(Double), bad
}

func number(_ raw: String) -> CellNumber {
    var s = raw.trimmingCharacters(in: .whitespaces)
    if s.isEmpty { return .empty }
    if s.contains(","), !s.contains(".") { s = s.replacingOccurrences(of: ",", with: ".") }
    else if s.contains(","), s.contains(".") { s = s.replacingOccurrences(of: ",", with: "") }
    // Digits with at most one point and an optional sign; no words ("Infinity", "nan", "eighty").
    let body = s.first == "-" || s.first == "+" ? s.dropFirst() : Substring(s)
    guard !body.isEmpty, body.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), body.filter({ $0 == "." }).count <= 1,
          body.contains(where: \.isNumber), let n = Double(s), n.isFinite
    else { return .bad }
    return .value(n)
}

/// Month words in the languages Strong and Hevy localise dates into; keys are lower case without accents.
private let months: [String: Int] = [
    "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12,
    "janv": 1, "fevr": 2, "mars": 3, "avri": 4, "avr": 4, "mai": 5, "juin": 6, "juil": 7, "aout": 8,
    "sept": 9, "octo": 10, "nove": 11, "dece": 12,
    "ene": 1, "fev": 2, "abr": 4, "ago": 8, "set": 9, "out": 10, "dic": 12,
    "mrz": 3, "mei": 5, "okt": 10, "dez": 12, "maart": 3, "mrt": 3,
    "gen": 1, "mag": 5, "giu": 6, "lug": 7, "ott": 10,
]

private func month(_ word: String) -> Int? {
    let k = word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    return months[k] ?? months[String(k.prefix(4))] ?? months[String(k.prefix(3))]
}

/// Wall-clock parts of a date cell.
struct WhenParts: Equatable {
    var year, month, day: Int
    var hour: Int?, minute: Int?, second: Int?
    /// Seconds east of UTC when the cell carries an offset or `Z`.
    var offset: Int?
}

/// "2020-12-30 18:51:52" · "2024-01-15T10:30:00Z" · "2024-01-15T10:30:00+05:30" · "2024-03-07" · "30 Jun 2025, 19:56"
/// · "21 août 2024, 18:00" · "Jun 30, 2025, 19:56" · "07/03/2024" (day first when ambiguous).
private let datePatterns: [String: NSRegularExpression] = Dictionary(uniqueKeysWithValues: [
    #"^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?:[T ](\d{1,2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?)?\s*(Z|[+-]\d{2}:?\d{2})?"#,
    #"^(\d{1,2})\s+(\p{L}{3,})\.?\s+(\d{4})(?:,?\s+(\d{1,2}):(\d{2}))?"#,
    #"^(\p{L}{3,})\.?\s+(\d{1,2}),?\s+(\d{4})(?:,?\s+(\d{1,2}):(\d{2}))?"#,
    #"^(\d{1,2})[/.](\d{1,2})[/.](\d{4})(?:[, ]+(\d{1,2}):(\d{2}))?"#,
].map { ($0, try! NSRegularExpression(pattern: $0)) })

func parseWhen(_ raw: String) -> WhenParts? {
    let v = raw.trimmingCharacters(in: .whitespaces)
    func groups(_ pattern: String) -> [String?]? {
        guard let re = datePatterns[pattern],
              let m = re.firstMatch(in: v, range: NSRange(v.startIndex..., in: v)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: v).map { String(v[$0]) } }
    }
    func int(_ s: String?) -> Int? { s.flatMap { Int($0) } }
    if let g = groups(#"^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?:[T ](\d{1,2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?)?\s*(Z|[+-]\d{2}:?\d{2})?"#) {
        var offset: Int?
        if let z = g[7] {
            if z == "Z" { offset = 0 } else {
                let digits = z.dropFirst().replacingOccurrences(of: ":", with: "")
                let h = Int(digits.prefix(2)) ?? 0, m = Int(digits.suffix(2)) ?? 0
                offset = (z.hasPrefix("-") ? -1 : 1) * (h * 3600 + m * 60)
            }
        }
        return WhenParts(year: int(g[1])!, month: int(g[2])!, day: int(g[3])!, hour: int(g[4]), minute: int(g[5]),
                         second: int(g[6]), offset: offset)
    }
    if let g = groups(#"^(\d{1,2})\s+(\p{L}{3,})\.?\s+(\d{4})(?:,?\s+(\d{1,2}):(\d{2}))?"#), let mon = month(g[2]!) {
        return WhenParts(year: int(g[3])!, month: mon, day: int(g[1])!, hour: int(g[4]), minute: int(g[5]))
    }
    if let g = groups(#"^(\p{L}{3,})\.?\s+(\d{1,2}),?\s+(\d{4})(?:,?\s+(\d{1,2}):(\d{2}))?"#), let mon = month(g[1]!) {
        return WhenParts(year: int(g[3])!, month: mon, day: int(g[2])!, hour: int(g[4]), minute: int(g[5]))
    }
    if let g = groups(#"^(\d{1,2})[/.](\d{1,2})[/.](\d{4})(?:[, ]+(\d{1,2}):(\d{2}))?"#) {
        let a = int(g[1])!, b = int(g[2])!
        let day = a > 12 ? a : b > 12 ? b : a
        let mon = day == a ? b : a
        return WhenParts(year: int(g[3])!, month: mon, day: day, hour: int(g[4]), minute: int(g[5]))
    }
    return nil
}

/// Outcome of turning a date cell into an instant.
enum WhenResult: Equatable { case date(Date, hadTime: Bool), bad, future }

/// A real calendar instant: no 31 February, no hour 25, not before 1900, not after tomorrow.
/// Cells without a zone are wall-clock time in `calendar`'s zone (the exporting apps write local time).
/// A cell without a time of day is placed at 18:00, as openGym does.
func instant(_ parts: WhenParts?, calendar local: Calendar, now: Date) -> WhenResult {
    guard let p = parts, p.year >= 1900, (1...12).contains(p.month), (1...31).contains(p.day),
          (p.hour ?? 0) < 24, (p.minute ?? 0) < 60, (p.second ?? 0) < 60 else { return .bad }
    var calendar = local
    if let offset = p.offset, let zone = TimeZone(secondsFromGMT: offset) { calendar.timeZone = zone }
    let components = DateComponents(year: p.year, month: p.month, day: p.day,
                                    hour: p.hour ?? 18, minute: p.minute ?? 0, second: p.second ?? 0)
    guard let date = calendar.date(from: components),
          calendar.component(.day, from: date) == p.day, calendar.component(.month, from: date) == p.month
    else { return .bad }
    if date > now.addingTimeInterval(36 * 3600) { return .future }
    return .date(date, hadTime: p.hour != nil)
}

/// Strong's workout length: "2h 38m", "52m", "1h", "45s", "01:23:45", "23:45" (minutes:seconds) or plain minutes.
/// Returns seconds, nil when the cell is empty or unreadable.
func durationSeconds(_ raw: String) -> Int? {
    let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
    if s.isEmpty { return nil }
    if s.contains(":") {
        let parts = s.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.allSatisfy({ $0 != nil }) else { return nil }
        let p = parts.map { $0! }
        if p.count == 3 { return p[0] * 3600 + p[1] * 60 + p[2] }
        if p.count == 2 { return p[0] * 60 + p[1] }
        return nil
    }
    let h = s.range(of: #"(\d+)\s*h"#, options: .regularExpression).map { Int(s[$0].filter(\.isNumber)) ?? 0 }
    let m = s.range(of: #"(\d+)\s*m"#, options: .regularExpression).map { Int(s[$0].filter(\.isNumber)) ?? 0 }
    let sec = s.range(of: #"(\d+)\s*s"#, options: .regularExpression).map { Int(s[$0].filter(\.isNumber)) ?? 0 }
    if h != nil || m != nil || sec != nil { return (h ?? 0) * 3600 + (m ?? 0) * 60 + (sec ?? 0) }
    if case .value(let minutes) = number(s), minutes >= 0 { return Int((minutes * 60).rounded()) }
    return nil
}

/// An effort rating. Blank means not rated; RPE has no 0 (an app writing 0 means "nothing here"); above 10 is capped.
func effort(_ raw: String) -> Double? {
    guard case .value(let n) = number(raw), n > 0 else { return nil }
    return min(10, (n * 100).rounded() / 100)
}
