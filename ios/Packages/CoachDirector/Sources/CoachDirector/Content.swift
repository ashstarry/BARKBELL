// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// One locale. Gender-specific recordings are optional paired alternates.
public struct AddressCopy: Codable, Sendable {
    public let neutral: String
    public let male, female: String?
    /// Returns the selected script, falling back to the neutral master.
    public func resolve(_ address: Address) -> String {
        switch address {
        case .male: return male ?? neutral
        case .female: return female ?? neutral
        case .neutral: return neutral
        }
    }
    var all: [String] { [neutral, male, female].compactMap { $0 } }
}

/// Bilingual production scripts.
public struct LocalizedCopy: Codable, Sendable {
    public let en, es: AddressCopy
    /// Select the script family for the requested production language.
    public subscript(_ language: Language) -> AddressCopy { language == .en ? en : es }
}

/// A stable editorial unit shared by the event router, audio manifest and history.
public struct CoachLine: Codable, Sendable {
    public let id: String
    public let coach: Coach
    public let tier: Tier
    public let scenario: Scenario
    public let exercise: String?
    public let group: ExerciseGroup?
    public let register: Register
    public let forms: [Form]
    public let text: LocalizedCopy
    public let audioStem: String?
    public let audioSeconds: Double?
    public let weight: Int
    public let cooldown: Cooldown
    public let tags: [Tag]
}

extension CoachLine {
    /// Content-relative stem for the selected text. A paired line without a neutral recording stays silent.
    public func clipStem(language: Language, address: Address) -> String? {
        guard let base = audioStem else { return nil }
        let paired = text[language].male != nil
        if paired && address == .neutral { return nil }
        let suffix = paired ? "." + address.rawValue : ""
        return "audio/\(coach.rawValue)/\(language.rawValue)/\(base).\(language.rawValue)\(suffix)"
    }
}

/// Structural error including the path of the offending field.
public struct PackError: LocalizedError, CustomStringConvertible {
    public let description: String
    public var errorDescription: String? { description }
    init(_ message: String) { description = message }
}

/// A strictly decoded pack. Editorial findings can be inspected before activation.
public struct LinePack: Decodable, Sendable {
    public let version: Int
    public let lines: [CoachLine]
    let playableByScenario: [Scenario: [CoachLine]]

    /// Decode v1 with strict key, identifier, type and cross-field checks.
    public static func load(_ data: Data) throws -> LinePack {
        do { return try JSONDecoder().decode(Self.self, from: data) }
        catch let DecodingError.keyNotFound(key, context) {
            throw PackError("\(context.codingPath.path).\(key.stringValue): missing field")
        } catch let DecodingError.typeMismatch(_, context) {
            throw PackError("\(context.codingPath.path): \(context.debugDescription)")
        } catch let DecodingError.valueNotFound(_, context) {
            throw PackError("\(context.codingPath.path): \(context.debugDescription)")
        } catch let DecodingError.dataCorrupted(context) {
            throw PackError("\(context.codingPath.path): \(context.debugDescription)")
        }
    }

    /// Load contentRoot/line-packs/*.json in filename order, rejecting ID
    /// collisions across files. Replace the active pack only after this succeeds.
    public static func load(directory contentRoot: URL) throws -> LinePack {
        let directory = contentRoot.appendingPathComponent("line-packs", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                options: [.skipsHiddenFiles])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var merged: [CoachLine] = [], ids = Set<String>(), playable = Set<String>()
        for file in files {
            do {
                let pack = try load(Data(contentsOf: file))
                // Each pack checked its lines when it was decoded: keep the verdicts, do not check 3,600 lines again.
                for group in pack.playableByScenario.values { playable.formUnion(group.map(\.id)) }
                for line in pack.lines {
                    guard ids.insert(line.id).inserted else { throw PackError("duplicate id \(line.id)") }
                    merged.append(line)
                }
            } catch { throw PackError("\(file.lastPathComponent): \(error.localizedDescription)") }
        }
        guard !merged.isEmpty else { throw PackError("line-packs: no packs found") }
        return LinePack(lines: merged, playable: playable)
    }

    /// `playable`: the ids already found playable (`isPlayable`) when their pack was decoded.
    private init(lines: [CoachLine], playable: Set<String>) {
        self.version = 1
        self.lines = lines
        playableByScenario = Dictionary(grouping: lines.filter { playable.contains($0.id) }, by: \.scenario)
    }

    /// Load the bundled text-only starter edition.
    public static func seed() throws -> LinePack {
        guard let url = Bundle.module.url(forResource: "seed_lines", withExtension: "json") else {
            throw PackError("Missing bundled seed_lines.json")
        }
        return try load(Data(contentsOf: url))
    }

    /// Reject properties from newer schemas rather than losing them during decode.
    public init(from decoder: Decoder) throws {
        let root = try decoder.closed("version lines")
        version = try root.decode(Int.self, forKey: Key("version"))
        guard version == 1 else { throw PackError("version: unsupported \(version)") }
        var rows = try root.nestedUnkeyedContainer(forKey: Key("lines"))
        var ids = Set<String>(), parsed: [CoachLine] = []
        while !rows.isAtEnd {
            let row = try rows.superDecoder()
            let fields = try row.closed("id coach tier scenario register exercise group forms text audioStem audioSeconds weight cooldown tags")
            let scripts = try fields.superDecoder(forKey: Key("text")).closed("en es")
            for language in Language.allCases {
                let key = Key(language.rawValue)
                guard scripts.contains(key) else { throw PackError("\(row.codingPath.path).text.\(language.rawValue): missing language") }
                _ = try scripts.superDecoder(forKey: key).closed("neutral male female")
            }
            let line = try CoachLine(from: row)
            let path = "\(row.codingPath.path) (\(line.id))"
            guard ids.insert(line.id).inserted else { throw PackError("\(path): duplicate id") }
            for id in [line.id, line.exercise, line.audioStem].compactMap({ $0 }) {
                guard id.range(of: #"^[a-z0-9][a-z0-9._-]*\z"#, options: .regularExpression) != nil else {
                    throw PackError("\(path): invalid identifier \(id)")
                }
            }
            guard (1...100).contains(line.weight), line.exercise == nil || line.group == nil,
                  !line.forms.isEmpty, Set(line.forms).count == line.forms.count,
                  !line.tags.isEmpty, Set(line.tags).count == line.tags.count,
                  (line.audioStem == nil) == (line.audioSeconds == nil), (line.audioSeconds ?? 1) > 0,
                  line.audioStem == nil || line.audioStem == line.id else {
                throw PackError("\(path): invalid weight, exercise selector, forms, tags or audio metadata")
            }
            for language in Language.allCases {
                let s = line.text[language]
                guard (s.male == nil) == (s.female == nil),
                      s.all.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                    throw PackError("\(path).text.\(language): empty copy or incomplete address pair")
                }
            }
            parsed.append(line)
        }
        guard !parsed.isEmpty else { throw PackError("lines: pack is empty") }
        lines = parsed
        playableByScenario = Dictionary(grouping: parsed.filter(\.isPlayable), by: \.scenario)
    }
}

private struct Key: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ value: String) { stringValue = value }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { return nil }
}

private extension Array where Element == CodingKey {
    var path: String { (["$"] + map(\.stringValue)).joined(separator: ".") }
}

private extension Decoder {
    func closed(_ names: String) throws -> KeyedDecodingContainer<Key> {
        let fields = try container(keyedBy: Key.self)
        let allowed = Set(names.split(separator: " ").map(String.init))
        for key in fields.allKeys {
            guard allowed.contains(key.stringValue) else { throw PackError("\(codingPath.path).\(key.stringValue): unknown field") }
            if try fields.decodeNil(forKey: key) { throw PackError("\(codingPath.path).\(key.stringValue): unexpected null") }
        }
        return fields
    }
}
