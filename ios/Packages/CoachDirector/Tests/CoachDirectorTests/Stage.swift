// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

/// VOICE-003: the app's side of the coach as a test bench, the way `CoachSession` drives it: every moment the director
/// issues goes into a `VoiceQueue`; the host starts the next line when the clip on air has ended (a clip always plays
/// to its end unless the user stops the coach) and its breather is over; a line goes on screen only when it starts;
/// balloons leave after `max(6, clip)` (full-screen lines stay until the next log). Time moves in quarter seconds.
/// It records what was heard, shown and dropped, and a readable timeline.
final class Stage {
    struct Heard { let moment: CoachMoment; let start: Double; var end: Double; var stopped = false }
    struct Shown { let moment: CoachMoment; let at: Double }

    let t: Timebox
    var d: Director
    var queue = VoiceQueue<Double>()
    var heard: [Heard] = []
    var shown: [Shown] = []
    var dropped: [(moment: CoachMoment, at: Double, why: String)] = []
    var log: [String] = []
    /// Times the screen showed another line than the one being heard (must stay empty).
    var mismatches: [String] = []
    /// The most lines ever waiting at once.
    var deepest = 0
    private var onAir: Int?
    /// When the host learns the clip on air ended (its end, or the watchdog's margin after it when the report is lost).
    private var learnsEnd: Double?
    private var screenEnds: Double?
    /// Fuzz knobs: the next clip's "finished" report is lost (the host's watchdog frees it 1 s late); the next clip's
    /// file turns out missing or broken when played (its words show, nothing plays).
    var loseNextReport = false
    var breakNextFile = false
    /// The lines the system stopped (a call, the app sent to the background without the workout session).
    var interrupted = 0
    let name: String

    init(_ pack: LinePack, coach: Coach = .mack, tier: Tier = .chill, language: Language = .en,
         address: Address = .neutral, talk: CoachSettings.Talk = .normal, seed: UInt64 = 11,
         hasClip: @escaping (String) -> Bool = { _ in true }) {
        t = Timebox()
        var settings = CoachSettings()
        settings.coach = coach
        settings.tier = tier
        settings.language = language
        settings.address = address
        settings.talk = talk
        let clock = t
        d = Director(pack: pack, settings: settings, clock: { clock.now }, random: Dice(seed: seed), hasClip: hasClip)
        name = coach.rawValue.capitalized
    }

    var now: Double { t.seconds }
    var speaking: Bool { onAir != nil }

    // MARK: driving

    @discardableResult
    func send(_ events: CoachEvent..., note: String? = nil) -> CoachMoment? { send(events, note: note) }

    @discardableResult
    func send(_ events: [CoachEvent], note: String? = nil) -> CoachMoment? {
        if let note { line(note) }
        // A set logged or the next set started: a full-screen line leaves (when nothing is being said over it).
        if events.contains(where: { if case .setLogged = $0 { true } else if case .nextSetStarted = $0 { true } else { false } }),
           screenEnds == nil, onAir == nil, queue.onScreen != nil {
            queue.cleared()
            _ = d.handle(.presentationEnded)
        }
        guard let m = d.handle(events) else { pump(); return nil }
        enqueue(m)
        return m
    }

    /// A pack-flow event as `CoachSession.reward` sends it: the director's screen is freed first (the flow shows its
    /// own line), the voice and the queue untouched.
    @discardableResult
    func reveal(_ event: CoachEvent, note: String? = nil) -> CoachMoment? {
        _ = d.handle(.presentationEnded)
        return send([event], note: note)
    }

    func enqueue(_ m: CoachMoment) {
        for gone in queue.add(m, now) { drop(gone.moment, "queue full") }
        deepest = max(deepest, queue.waiting.count)
        pump()
        if queue.waiting.contains(where: { $0.moment.line.id == m.line.id }) {
            line("queued \(label(m))" + (speaking ? " (the coach is still talking)" : " (breather)"))
        }
    }

    /// Time passes to `s`, the host's loop running every quarter second.
    func at(_ s: Double) {
        while t.seconds < s - 1e-9 {
            t.seconds = min(s, t.seconds + 0.25)
            pump()
            // The host asks the director once a second while an exercise's first line waits (`CoachSession`).
            if d.openerPending, abs(t.seconds.rounded() - t.seconds) < 1e-9, let m = d.handle([]) { enqueue(m) }
        }
        pump()
    }

    func pump() {
        if let i = onAir, now >= (learnsEnd ?? heard[i].end) - 1e-9 {
            queue.finished(at: t.start.addingTimeInterval(learnsEnd ?? heard[i].end))
            onAir = nil
            learnsEnd = nil
        }
        if let end = screenEnds, now >= end - 1e-9, onAir == nil {
            screenEnds = nil
            queue.cleared()
            _ = d.handle(.presentationEnded)
        }
        let director = d
        let clock = t
        let (start, gone) = queue.next(at: t.now, speaking: speaking) { director.stillDue($0.moment, at: clock.now) }
        for entry in gone { drop(entry.moment, "stale") }
        if let entry = start {
            let m = entry.moment
            shown.append(Shown(moment: m, at: now))
            if m.audioStem != nil, m.line.audioSeconds != nil, breakNextFile {
                breakNextFile = false
                queue.finished(at: t.now)
                line("\(name) [file missing: words only]: “\(m.text)”")
            } else if m.audioStem != nil, let seconds = m.line.audioSeconds {
                heard.append(Heard(moment: m, start: now, end: now + seconds))
                onAir = heard.count - 1
                if loseNextReport {
                    loseNextReport = false
                    learnsEnd = now + seconds + 1
                }
                line("\(name): “\(m.text)” (\(String(format: "%.1f", seconds)) s, \(m.line.id))")
            } else {
                line("\(name) [words only]: “\(m.text)” (\(m.line.id))")
            }
            screenEnds = m.dismissal == .automatic ? now + max(6, m.audioStem == nil ? 0 : m.line.audioSeconds ?? 0) : nil
        }
        if let i = onAir, queue.onScreen?.line.id != heard[i].moment.line.id {
            mismatches.append(String(format: "%.2f s: on screen %@ while %@ plays", now, queue.onScreen?.line.id ?? "nothing",
                                     heard[i].moment.line.id))
        }
        if queue.waiting.isEmpty && onAir == nil { d.voiceQuiet(at: t.now) }
    }

    /// The system stops the clip on air (a call, Siri, another app taking the audio, the headphones gone with
    /// "Headphones only", the app in the background without the workout session): the host's audio reports it ended.
    func systemStops(_ why: String) {
        guard let i = onAir else { return }
        heard[i].end = now
        heard[i].stopped = true
        onAir = nil
        learnsEnd = nil
        interrupted += 1
        queue.finished(at: t.now)
        line("system: \(why) (the clip stops)")
    }

    /// The user's own stop (mute, voice off, ending or discarding the workout): the clip on air stops, the queue goes.
    func userStops(_ why: String) {
        if let i = onAir {
            heard[i].end = now
            heard[i].stopped = true
            onAir = nil
            learnsEnd = nil
            queue.finished(at: t.now)
        }
        for entry in queue.flush() { drop(entry.moment, why) }
        d.voiceQuiet(at: t.now)
        line("user: \(why) (the coach stops)")
    }

    private func drop(_ m: CoachMoment, _ why: String) {
        dropped.append((m, now, why))
        line("dropped \(label(m)) (\(why))")
    }

    private func label(_ m: CoachMoment) -> String {
        "\(m.line.scenario) \(m.line.id)" + (m.audioStem == nil ? " [words]" : "")
    }

    func line(_ text: String) { log.append(String(format: "%6.2f s  ", now) + text) }

    // MARK: checks

    /// Nothing cut (but by the user), no overlap, every breather kept, the screen always on the line being heard,
    /// the queue never deeper than its capacity.
    /// Nothing playing, nothing waiting.
    var idle: Bool { onAir == nil && queue.waiting.isEmpty }

    func assertNatural(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(mismatches.isEmpty, "\(label): \(mismatches.prefix(3))", file: file, line: line)
        XCTAssertLessThanOrEqual(deepest, ChatterRules.queueCapacity, label, file: file, line: line)
        for clip in heard where !clip.stopped {
            XCTAssertEqual(clip.end - clip.start, clip.moment.line.audioSeconds ?? 0, accuracy: 0.001,
                           "\(label): \(clip.moment.line.id) cut", file: file, line: line)
        }
        let sorted = heard.sorted { $0.start < $1.start }
        for (a, b) in zip(sorted, sorted.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.start, a.end - 0.001, "\(label): \(b.moment.line.id) over \(a.moment.line.id)", file: file, line: line)
        }
        // Breathers: from the end of the line heard before, or from when a words-only line went up.
        var quiet: (at: Double, id: String)?
        for s in shown {
            if let q = quiet {
                let gap = s.moment.urgent ? ChatterRules.urgentBreather : ChatterRules.breather
                XCTAssertGreaterThanOrEqual(s.at, q.at + gap - 0.001,
                                            "\(label): \(s.moment.line.id) at \(s.at) only \(s.at - q.at) s after \(q.id)", file: file, line: line)
            }
            if let clip = heard.first(where: { $0.start == s.at && $0.moment.line.id == s.moment.line.id }) {
                quiet = (clip.end, s.moment.line.id)
            } else {
                quiet = (s.at, s.moment.line.id)
            }
        }
    }
}
