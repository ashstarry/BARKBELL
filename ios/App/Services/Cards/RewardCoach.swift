// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import Foundation

/// Coach deck history stays on this device. Both sides of a workout use the same deck.
enum LocalCoachState {
    static let pack: LinePack? = {
        if let root = Bundle.main.resourceURL?.appendingPathComponent("Content"),
           let installed = try? LinePack.load(directory: root) { return installed }
        return try? LinePack.seed()
    }()

    static func settings(for profile: UserProfile) -> CoachSettings {
        var value = CoachSettings()
        value.coach = Coach(rawValue: profile.coachID) ?? .mack
        value.tier = Tier(rawValue: profile.tier) ?? .chill
        value.language = profile.languageCode.hasPrefix("es") ? .es : .en
        value.address = Address(rawValue: profile.addressMode) ?? .neutral
        value.pounds = profile.weightUnit == "lb"
        value.textOnly = !profile.voiceEnabled
        // TASK-033: Settings › Sound › "Coach talk" replaced "Speech balloons"; every balloon shows (Quiet is the
        // events only, as "Key ones" left them).
        // DECISION: a stored "None" / "Key ones" no longer hides balloons (no row could undo it); it becomes Quiet.
        value.visibility = .all
        value.talk = CoachTalk.current
        return value
    }

    private static func file(for id: UUID) throws -> URL {
        let fm = FileManager.default
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                 appropriateFor: nil, create: true)
        var folder = support.appendingPathComponent("DeviceCoach", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        return folder.appendingPathComponent(id.uuidString + ".json")
    }

    static func load(for id: UUID) -> DirectorState {
        guard let url = try? file(for: id), let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(DirectorState.self, from: data) else { return .init() }
        return state
    }

    static func save(_ state: DirectorState, for id: UUID) throws {
        let data = try JSONEncoder().encode(state)
        try data.write(to: file(for: id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
