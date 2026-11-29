// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import CryptoKit
import DesignSystem
import SwiftUI

/// TASK-021: Admin › 5 Coach › "Sound effects". Whether effects may play right now (and why not), every sound by name
/// with its file's state (ready, stand-in, missing), a key that plays it through the real engine (so the switch, a
/// call and the coach apply as in the app), and every moment with its haptic. English only, like the panel.
/// The ring/silent switch cannot be read: on silent nothing is heard, by design.
struct AdminSoundList: View {
    @State private var now = SoundEffects.shared.status
    @State private var missing = Set(SoundEffects.shared.missing)
    @State private var line: String?
    @AppStorage(SoundEffects.enabledKey) private var enabled = true
    @AppStorage(HeadphonesOnly.key) private var headphonesOnly = false
    private let standIns = AdminSoundStandIns.load()

    var body: some View {
        List {
            if let line {
                Text(verbatim: line).font(.footnote.monospaced()).foregroundStyle(BBColor.lime)
                    .accessibilityIdentifier("admin.sound.message")
            }
            Section {
                LabeledContent("Effects allowed now") {
                    Text(verbatim: now.allowed ? "yes" : "no").foregroundStyle(now.allowed ? BBColor.lime : .secondary)
                }.accessibilityIdentifier("admin.sound.allowed")
                Toggle("Settings › Sound › Sound effects", isOn: $enabled)
                Toggle("Settings › Sound › Headphones only", isOn: $headphonesOnly)
                    .accessibilityIdentifier("admin.sound.headphonesOnly")
                LabeledContent("Phone's own speaker (Headphones only on)") {
                    Text(verbatim: now.phoneSpeaker ? "yes: nothing plays" : "no")
                }.accessibilityIdentifier("admin.sound.phoneSpeaker")
                LabeledContent("Phone call or interruption") { Text(verbatim: now.call ? "yes: nothing plays" : "no") }
                LabeledContent("Coach speaking or about to") { Text(verbatim: now.coachSpeaking ? "yes: effects wait" : "no") }
                LabeledContent("This launch plays sounds") {
                    Text(verbatim: now.silentBuild ? "no (test or fixture launch)" : "yes")
                }
                LabeledContent("Files missing") { Text(verbatim: "\(missing.count) of \(SoundEffect.allCases.count)") }
            } header: { Text(verbatim: "Now") } footer: {
                Text(verbatim: "The ring/silent switch can't be read by any app: on silent, effects are muted by the system. They play at the media volume (the music's), through headphones when connected, and never lower your music.")
            }
            Section("Sounds") {
                ForEach(SoundEffect.allCases, id: \.self) { sound in
                    Button { line = "\(sound.rawValue): \(SoundEffects.shared.play(sound).rawValue)"; refresh() } label: {
                        HStack {
                            Text(verbatim: sound.rawValue).font(.body.monospaced())
                            Spacer()
                            Text(verbatim: state(sound)).font(.footnote).foregroundStyle(missing.contains(sound) ? .red : .secondary)
                        }
                    }
                    .accessibilityIdentifier("admin.sound." + sound.rawValue)
                }
            }
            Section {
                ForEach(SoundMoment.allCases, id: \.self) { moment in
                    Button { line = "\(moment.rawValue) → \(moment.sound.rawValue): \(SoundEffects.shared.cue(moment).rawValue)"; refresh() } label: {
                        LabeledContent(moment.rawValue) {
                            Text(verbatim: "\(moment.sound.rawValue) · \(describe(moment.haptic))").font(.footnote)
                        }
                    }
                    .accessibilityIdentifier("admin.sound.moment." + moment.rawValue)
                }
            } header: { Text(verbatim: "Moments (sound + haptic)") } footer: {
                Text(verbatim: "\"view's own\": the screen plays that haptic itself, so it is not felt from here.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(BBColor.background)
        .navigationTitle("Sound effects")
        .task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func refresh() {
        now = SoundEffects.shared.status
        missing = Set(SoundEffects.shared.missing)
    }

    private func state(_ sound: SoundEffect) -> String {
        if missing.contains(sound) { return "missing" }
        if let url = SoundEffects.bundledFile(sound), standIns.isStandIn(sound, at: url) { return "stand-in" }
        return "ready"
    }

    private func describe(_ haptic: MomentHaptic) -> String {
        switch haptic {
        case .existing: "view's own haptic"
        case .none: "no haptic"
        case .light: "light"
        case .medium: "medium"
        case .heavy: "heavy"
        case .rigid: "rigid"
        case .success: "success"
        }
    }
}

/// The stand-ins' sidecar (`Sounds/standins.json`, written by `ios/tools/sound/synth_placeholders.py`): a bundled
/// file whose SHA-256 matches its entry is still a synthesized stand-in, not the real sound.
struct AdminSoundStandIns {
    private let digests: [String: String]

    static func load(bundle: Bundle = .main) -> AdminSoundStandIns {
        guard let url = bundle.url(forResource: "standins", withExtension: "json", subdirectory: "Sounds"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = json["files"] as? [String: [String: Any]] else { return AdminSoundStandIns(digests: [:]) }
        return AdminSoundStandIns(digests: files.compactMapValues { $0["sha256"] as? String })
    }

    func isStandIn(_ sound: SoundEffect, at url: URL) -> Bool {
        guard let expected = digests[sound.fileName], let data = try? Data(contentsOf: url) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == expected
    }
}
#endif
