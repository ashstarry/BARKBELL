// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// Founder, 2026-11-29: the phone can tell whether the watch app is up with this workout (`WatchPresence`: installed
/// but not following), and a watch that has not joined is a first-rank event: the coach's paper rises over the logger
/// and says so (mock-up b26b; a lime strip floating over the pack strip was tried first and refused). It revises
/// `docs/02` §5.41's "never a not-connected warning" for this one moment only. Once per workout; "No watch today"
/// silences it for the day; someone who never trains with the watch on is left alone: after `limit` workouts in a row
/// where the paper showed and the watch never joined, it stops until the watch joins once.
enum WatchNudge {
    /// Seconds into the workout before the paper: a watch on the wrist opens its app at the phone's first wake and
    /// has joined well before this, so the paper never shows for it.
    static let after: TimeInterval = 12
    /// How long the paper stays after the watch has joined, showing its tick.
    static let joinedStay: TimeInterval = 1.2
    static let limit = 3
    static let ignoredKey = "watch.nudge.ignored"
    static let workoutKey = "watch.nudge.workout"
    static let mutedDayKey = "watch.nudge.mutedDay"

    /// Whether the paper may show at all for this state of the watch (founder, 2026-11-29: it must be right):
    /// - `.none`, no watch paired: never.
    /// - `.available`, a watch without our app: never (the install paper at START is the one for that).
    /// - `.installed`, our app is on the watch but it is not running in front (the watch is off the wrist, locked, or
    ///   left at home): this is the case the paper is for.
    /// - `.connected`, the watch app is up and reachable but has not sent its first heartbeat yet: wait, it is joining.
    /// - `.following`: it has joined; nothing to say.
    static func applies(_ state: WatchPresence.State) -> Bool { state == .installed }
    /// The states in which it is still worth waiting to see (the watch may yet fall back to `.installed`).
    static func mayStillApply(_ state: WatchPresence.State) -> Bool { state == .installed || state == .connected }

    /// The paper is for this state; it has not been ignored too often, has not been shown for this workout and was not
    /// silenced today.
    static func due(_ state: WatchPresence.State, ignored: Int, shownForThisWorkout: Bool, mutedToday: Bool) -> Bool {
        applies(state) && ignored < limit && !shownForThisWorkout && !mutedToday
    }

    /// `due` from the stored memory, for the workout that started at `started`.
    @MainActor static func due(started: Date, now: Date, presence: WatchPresence? = nil,
                               defaults: UserDefaults = .standard) -> Bool {
        due((presence ?? .current).state, ignored: defaults.integer(forKey: ignoredKey),
            shownForThisWorkout: defaults.double(forKey: workoutKey) == started.timeIntervalSince1970,
            mutedToday: defaults.double(forKey: mutedDayKey) == day(now))
    }
    /// The paper is going up for this workout.
    static func shown(started: Date, defaults: UserDefaults = .standard) {
        defaults.set(started.timeIntervalSince1970, forKey: workoutKey)
        defaults.set(defaults.integer(forKey: ignoredKey) + 1, forKey: ignoredKey)
    }
    static func muteToday(now: Date, defaults: UserDefaults = .standard) { defaults.set(day(now), forKey: mutedDayKey) }
    /// The watch joined: the paper was not ignored after all.
    static func joined(defaults: UserDefaults = .standard) { defaults.set(0, forKey: ignoredKey) }
    private static func day(_ date: Date) -> Double { Calendar.current.startOfDay(for: date).timeIntervalSince1970 }
}

/// The paper itself: the title, one line, what the watch is doing, GOT IT, and "No watch today". When the watch joins,
/// the status line turns into a tick and the paper closes itself.
struct WatchAsleepSheet: View {
    var presence: WatchPresence = .current
    let close: () -> Void
    let notToday: () -> Void
    @Environment(\.locale) private var locale
    @State private var height: CGFloat = 0
    private var joined: Bool { presence.state == .following }

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        LoggerPaperSheet(height: $height) {
            HStack(alignment: .center, spacing: 10) {
                WatchSymbol(solid: false, size: 36, color: BBColor.ink).rotationEffect(.degrees(-8)).accessibilityHidden(true)
                BBSwapTitle(copy.text("watch.asleep.title"))
            }
            .padding(.top, 6)
            Text(verbatim: copy.text("watch.asleep.line"))
                .font(BBFont.face(.barlow(800, italic: true), 18, relativeTo: .body)).foregroundStyle(BBColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            HStack(spacing: 6) {
                if joined { BBIcon(.check, size: 15, stroke: 3.2).foregroundStyle(BBColor.ink) }
                Text(verbatim: copy.text(joined ? "watch.asleep.joined" : "watch.install.waiting"))
                    .font(BBFont.face(.barlow(joined ? 800 : 600), 15, relativeTo: .callout)).tracking(15 * 0.03)
                    .foregroundStyle(joined ? BBColor.ink : BBColor.paperCaption)
            }
            .padding(.top, 12).padding(.bottom, 14)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(joined ? "watch.asleep.joined" : "watch.asleep.waiting")
            VStack(spacing: 12) {
                Button(action: close) {
                    BBSwapRow(Text(verbatim: copy.text("watch.asleep.ok")), lit: true, leading: { EmptyView() }) {
                        BBIcon(.arrow, size: 18, stroke: 3)
                    }
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.back)
                .accessibilityIdentifier("watch.asleep.ok")
                Button(action: notToday) {
                    Text(verbatim: copy.text("watch.asleep.notToday"))
                        .font(BBFont.face(.barlow(700), 16, relativeTo: .callout)).tracking(16 * 0.06)
                        .textCase(.uppercase).underline().foregroundStyle(BBColor.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.back)
                .accessibilityIdentifier("watch.asleep.notToday")
            }
        }
        .task(id: joined) {
            guard joined else { return }
            WatchNudge.joined()
            try? await Task.sleep(for: .seconds(WatchNudge.joinedStay))
            if !Task.isCancelled { close() }
        }
    }
}
