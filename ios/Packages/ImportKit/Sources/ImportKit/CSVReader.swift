// SPDX-License-Identifier: AGPL-3.0-only
// Adapted from openGym frontend/src/lib/import-csv.js (parseCSV, delimiterOf) at e4a68a94.
import Foundation

/// One physical record of a CSV file: its cells and the 1-based line number it starts on.
public struct CSVRecord: Equatable, Sendable {
    /// Cell texts, unquoted, untrimmed.
    public var cells: [String]
    /// The file line the record starts on (a quoted cell may span several lines).
    public var line: Int
}

/// A real CSV reader: quoted fields, separators and line breaks inside quotes, doubled quotes, BOM, CRLF and CR.
/// The separator is decided by the header line: more `;` than `,` outside quotes means `;` (Strong's newer export
/// and spreadsheets saved in comma-decimal locales).
public enum CSVReader {
    /// Picks `;` or `,` from the first line, ignoring quoted text.
    public static func separator(of text: String) -> Character {
        var semicolons = 0, commas = 0, quoted = false
        for c in text {
            if c == "\"" { quoted.toggle(); continue }
            if quoted { continue }
            if c == "\n" || c == "\r" { break }
            if c == ";" { semicolons += 1 } else if c == "," { commas += 1 }
        }
        return semicolons > commas ? ";" : ","
    }

    /// Splits the text into records. Empty lines are dropped. Never throws: an unterminated quote ends at file end.
    public static func records(_ text: String, separator: Character? = nil) -> [CSVRecord] {
        var s = Substring(text)
        if s.first == "\u{FEFF}" { s = s.dropFirst() }
        let sep = separator ?? Self.separator(of: String(s))
        var out: [CSVRecord] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var line = 1, start = 1
        var iterator = s.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = iterator.next()
        func flushRow() {
            row.append(field); field = ""
            if row.contains(where: { !$0.isEmpty }) { out.append(CSVRecord(cells: row, line: start)) }
            row = []
        }
        while let c = pending {
            pending = iterator.next()
            if quoted {
                if c == "\"" {
                    if pending == "\"" { field.unicodeScalars.append("\""); pending = iterator.next() } else { quoted = false }
                } else {
                    if c == "\n" { line += 1 } else if c == "\r" { if pending != "\n" { line += 1 } }
                    field.unicodeScalars.append(c)
                }
            } else if c == "\"" {
                quoted = true
            } else if Character(c) == sep {
                row.append(field); field = ""
            } else if c == "\n" || c == "\r" {
                if c == "\r", pending == "\n" { pending = iterator.next() }
                flushRow()
                line += 1
                start = line
            } else {
                field.unicodeScalars.append(c)
            }
        }
        flushRow()
        return out
    }
}
