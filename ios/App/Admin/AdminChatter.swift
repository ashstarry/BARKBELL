// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import BarkbellData
import CoachDirector
import DesignSystem
import SwiftUI

/// TASK-033: Admin › 5 Coach › "Coach talk". For the current moment, whether each rule lets a line of rest chatter or
/// set talk through and why not; the timing rules as built; and every chatter line of the current coach with a key
/// that plays its clip (through the real voice, so the switch, a call and "Headphones only" apply; nothing is spent).
/// English only, like the panel; the lines show in the app's language.
struct AdminChatterPage: View {
    let coach: CoachSession
    @State private var tick = 0
    @State private var message: String?
    @Environment(\.locale) private var locale

    var body: some View {
        let _ = tick
        let spanish = locale.language.languageCode?.identifier == "es"
        List {
            if let message {
                Text(verbatim: message).font(.footnote.monospaced()).foregroundStyle(BBColor.lime)
                    .accessibilityIdentifier("admin.chatter.message")
            }
            checks("Rest chatter now", coach.talkChecks(rest: true), id: "rest")
            checks("Set talk now", coach.talkChecks(rest: false), id: "set")
            Section {
                // TASK-035: why the last line of the workout was or was not spoken.
                Text(verbatim: coach.directorState?.lastTalkVerdict ?? "no line yet in this workout")
                    .font(.footnote).accessibilityIdentifier("admin.chatter.verdict")
            } header: { Text(verbatim: "Last line") }
            Section {
                ForEach(Self.rules(coach.talk), id: \.self) { Text(verbatim: $0).font(.footnote) }
            } header: { Text(verbatim: "Rules as built · Coach talk: \(coach.talk.rawValue)") }
            Section {
                ForEach(CoachSettings.Talk.allCases, id: \.self) { level in
                    Text(verbatim: Self.numbers(level)).font(.footnote.monospaced())
                }
            } header: { Text(verbatim: "The levels side by side") }
            lines("Rest chatter (long lines)", .ambient, spanish: spanish)
            lines("Set talk · hype", .hype, spanish: spanish)
            lines("Set talk · cues", .cue, spanish: spanish)
        }
        .scrollContentBackground(.hidden)
        .background(BBColor.background)
        .navigationTitle("Coach talk")
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                tick &+= 1
            }
        }
    }

    /// TASK-035: the rules of `talk` (the director's own numbers), then the ones every level shares.
    static func rules(_ talk: CoachSettings.Talk) -> [String] {
        talk.rules + [
            "Rest chatter is spoken only when its clip ends 12 s before the rest does; rests under 90 s use the shorter half of the lines. Otherwise its words show (the second line on Chatty: not said).",
            "Set talk ends inside the set's window; spoken or not said at all. A slot waits for the spacing while it is open (set talk 4–16 s in, rest chatter 15–40 s in).",
            "Never while resting (set talk), past the window (yellow, red), paused, on a care day (short night, failed set, Rest Shield), with an input sheet open or a line on screen (set talk may replace the rest-over call once its clip is over). Nothing is queued; events always win.",
            "Each pool is a no-repeat deck: spent inside a workout it is shuffled again, never the same line twice in a row. Logging the set fades set talk out at once, so the clink is heard.",
        ]
    }

    /// One level's numbers on one line.
    static func numbers(_ talk: CoachSettings.Talk) -> String {
        func cap(_ value: Int?) -> String { value.map(String.init) ?? "∞" }
        func gap(_ value: TimeInterval?) -> String { value.map { "\(Int($0))" } ?? "–" }
        return "\(talk.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0)) call 1/\(talk.restCallEvery) · rest cap \(cap(talk.restChatterCap))"
            + " · set cap \(cap(talk.setTalkCap)) · gaps \(gap(talk.shortGap))/\(gap(talk.longGap)) s"
    }

    @ViewBuilder private func checks(_ title: String, _ rows: [TalkCheck], id: String) -> some View {
        Section {
            ForEach(rows) { row in
                LabeledContent {
                    Text(verbatim: (row.ok ? "✓ " : "✗ ") + row.detail)
                        .font(.footnote).multilineTextAlignment(.trailing)
                        .foregroundStyle(row.ok ? BBColor.lime : Color(red: 1, green: 0.42, blue: 0.35))
                } label: { Text(verbatim: row.rule) }
                .accessibilityIdentifier("admin.chatter.\(id).\(row.rule)")
            }
        } header: {
            let open = !rows.isEmpty && rows.allSatisfy(\.ok)
            Text(verbatim: title + (open ? " · a line may come" : " · nothing now"))
        }
    }

    @ViewBuilder private func lines(_ title: String, _ scenario: Scenario, spanish: Bool) -> some View {
        let rows = coach.chatterLines(scenario)
        Section {
            ForEach(rows, id: \.id) { line in
                Button { play(line) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: (spanish ? line.text.es : line.text.en).neutral).foregroundStyle(BBColor.text)
                        Text(verbatim: line.id + (line.audioSeconds.map { String(format: " · %.1f s", $0) } ?? " · no clip"))
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("admin.chatter.line." + line.id)
            }
        } header: { Text(verbatim: "\(title) · \(rows.count)") }
    }

    private func play(_ line: CoachLine) {
        guard let moment = coach.playSample(line.id) else { message = "\(line.id): not playable"; return }
        message = moment.audioStem == nil ? "\(line.id): no clip on this device (its voice pack?)"
            : String(format: "%@: playing (%.1f s)", line.id, line.audioSeconds ?? 0)
    }
}

/// The admin page as a screen fixture (`admin.chatter`): a silent coach 16 s into a 90 s rest of a workout.
struct AdminChatterFixture: View {
    enum State: String, CaseIterable { case chatter }
    let state: State
    @SwiftUI.State private var coach: CoachSession

    init(state: State, spanish: Bool) {
        self.state = state
        _coach = SwiftUI.State(initialValue: Self.sample(spanish: spanish))
    }

    var body: some View {
        NavigationStack { AdminChatterPage(coach: coach) }
            .preferredColorScheme(.dark)
    }

    private final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_796_252_400) }

    @MainActor static func sample(spanish: Bool) -> CoachSession {
        let clock = Clock()
        let voices = VoicePackManager(index: nil, library: .shared, source: LocalVoicePackSource(roots: []), enabled: false)
        let coach = CoachSession(clock: { clock.now }, seed: 33, persist: false, automaticDismissal: false,
                                 audio: CoachAudio(muted: true), voices: voices)
        let profile = UserProfile()
        profile.coachID = "mack"
        profile.tier = "drill"
        profile.voiceEnabled = true
        profile.languageCode = spanish ? "es" : "en"
        coach.configure(profile)
        coach.send(.workoutStarted(id: "admin-chatter"))
        coach.endPresentation()
        clock.now += 120
        coach.send(.restStarted(id: "admin-rest", duration: 90, heavy: false))
        clock.now += 16
        return coach
    }
}
#endif
