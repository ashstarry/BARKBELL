// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// One full voice pack: one coach in one language (`docs/02` §5.38, TASK-013).
struct VoicePackID: Hashable, Sendable, CustomStringConvertible {
    let coach: String
    /// "en" or "es".
    let language: String

    /// Any profile language code ("en-US", "es", "es-MX") maps to the pack language.
    init(coach: String, language: String) {
        self.coach = coach.lowercased()
        self.language = language.lowercased().hasPrefix("es") ? "es" : "en"
    }
    /// The On-Demand Resources tag (`project.yml`).
    var tag: String { "voice-\(coach)-\(language)" }
    /// The folder inside the asset pack and under Application Support/VoicePacks.
    var folder: String { "\(coach)-\(language)" }
    var description: String { folder }
}

/// `Content/voice-packs.json`, written by `ios/tools/content/sync_content.py`: the starter set and, per pack, every
/// file with its size. A delivered pack is checked against this bundled copy, never against itself.
struct VoicePackIndex: Codable, Sendable {
    struct Starter: Codable, Sendable {
        let bytes: Int64
        let files: Int
        let dropped: [String]
    }
    struct File: Codable, Sendable, Equatable {
        let name: String
        let bytes: Int64
    }
    struct Pack: Codable, Sendable {
        let tag: String
        let coach: String
        let language: String
        let folder: String
        let bytes: Int64
        let files: [File]
        var id: VoicePackID { VoicePackID(coach: coach, language: language) }
    }
    let version: Int
    let starter: Starter
    let packs: [Pack]

    func pack(_ id: VoicePackID) -> Pack? { packs.first { $0.id == id } }

    /// The copy in the app bundle; nil when the content was not synced (then every line is text or starter only).
    static let bundled: VoicePackIndex? = load(Bundle.main.resourceURL?.appendingPathComponent("Content/voice-packs.json"))

    static func load(_ url: URL?) -> VoicePackIndex? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(VoicePackIndex.self, from: data)
    }
}

/// Where a coach clip is on this device: a downloaded full pack (Application Support/VoicePacks/<coach>-<lang>/,
/// excluded from backup) wins, else the built-in starter (`Content/starter/<coach>/<lang>/`), else nothing.
/// Thread-safe: the director asks it from wherever it runs.
final class VoiceLibrary: @unchecked Sendable {
    enum InstallError: Error, Equatable { case rejected }

    /// `<bundle>/Content/starter`, nil without synced content.
    let starterRoot: URL?
    /// `Application Support/VoicePacks`.
    let packsRoot: URL
    private let files = FileManager.default

    init(starterRoot: URL?, packsRoot: URL) {
        self.starterRoot = starterRoot
        self.packsRoot = packsRoot
    }

    /// The app's library. "Delete my data" removes `packsRoot` (`DataWipe.live`).
    static let shared = VoiceLibrary(
        starterRoot: Bundle.main.resourceURL?.appendingPathComponent("Content/starter", isDirectory: true),
        packsRoot: VoiceLibrary.defaultPacksRoot)

    static var defaultPacksRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoicePacks", isDirectory: true)
    }

    // MARK: resolving a clip

    /// A director stem ("audio/<coach>/<lang>/<id>.<lang>[.male|.female]", optionally with ".m4a" / ".caf") to a file.
    /// Only a file of that coach and language can come back: the name must start with the coach, the folder pair
    /// must be a known coach and language, and nothing may climb out of the folder.
    func url(forStem relativePath: String) -> URL? {
        let ext = (relativePath as NSString).pathExtension
        let base = ["caf", "m4a"].contains(ext) ? (relativePath as NSString).deletingPathExtension : relativePath
        let parts = base.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts[0] == "audio", !base.contains(".."),
              ["mack", "roxie", "rocco", "vera"].contains(parts[1]), ["en", "es"].contains(parts[2]) else { return nil }
        let (coach, language, name) = (parts[1], parts[2], parts[3])
        guard name.hasPrefix(coach + "."), name.contains("." + language) else { return nil }
        let id = VoicePackID(coach: coach, language: language)
        var candidates: [URL] = []
        if isMarkedReady(id) { candidates.append(packsRoot.appendingPathComponent(id.folder, isDirectory: true)) }
        if let starterRoot { candidates.append(starterRoot.appendingPathComponent(coach).appendingPathComponent(language)) }
        for folder in candidates {
            for ext in ["m4a", "caf"] {
                let url = folder.appendingPathComponent(name + "." + ext)
                if files.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }

    // MARK: installed packs

    func folder(_ id: VoicePackID) -> URL { packsRoot.appendingPathComponent(id.folder, isDirectory: true) }
    private func marker(_ id: VoicePackID) -> URL { packsRoot.appendingPathComponent(id.folder + ".ready") }

    /// The pack was copied and verified (its marker is written last).
    func isMarkedReady(_ id: VoicePackID) -> Bool { files.fileExists(atPath: marker(id).path) }

    /// Marked ready and still exactly the files and sizes of the index.
    func isComplete(_ pack: VoicePackIndex.Pack) -> Bool {
        isMarkedReady(pack.id) && Self.matches(folder(pack.id), pack)
    }

    /// The folder holds exactly the pack's files, each at its indexed size.
    static func matches(_ folder: URL, _ pack: VoicePackIndex.Pack) -> Bool {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return false }
        let present = names.filter { !$0.hasPrefix(".") }
        guard present.count == pack.files.count else { return false }
        for file in pack.files {
            let path = folder.appendingPathComponent(file.name).path
            guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber,
                  size.int64Value == file.bytes else { return false }
        }
        return true
    }

    /// Copies a delivered pack into the library: only the indexed files, into a staging folder; verifies count and
    /// sizes; then moves it in place and writes the ready marker. A pack that fails is discarded.
    func install(from delivered: URL, pack: VoicePackIndex.Pack) throws {
        try prepareRoot()
        let staging = packsRoot.appendingPathComponent(".incoming-" + pack.folder, isDirectory: true)
        try? files.removeItem(at: staging)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        for file in pack.files {
            let source = delivered.appendingPathComponent(file.name)
            guard files.fileExists(atPath: source.path) else { throw InstallError.rejected }
            try files.copyItem(at: source, to: staging.appendingPathComponent(file.name))
        }
        guard Self.matches(staging, pack) else { throw InstallError.rejected }
        try? files.removeItem(at: marker(pack.id))
        try? files.removeItem(at: folder(pack.id))
        try files.moveItem(at: staging, to: folder(pack.id))
        try Data(String(pack.bytes).utf8).write(to: marker(pack.id), options: .atomic)
    }

    /// Removes a downloaded pack; the starter clips stay in the app.
    func remove(_ id: VoicePackID) {
        try? files.removeItem(at: marker(id))
        try? files.removeItem(at: folder(id))
    }

    private func prepareRoot() throws {
        guard !files.fileExists(atPath: packsRoot.path) else { return }
        try files.createDirectory(at: packsRoot, withIntermediateDirectories: true)
        // Re-downloadable content stays out of the device backup (and out of iCloud: §5.42).
        var root = packsRoot
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
    }
}
