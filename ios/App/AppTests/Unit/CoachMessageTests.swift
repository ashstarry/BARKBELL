// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import CoachDirector
import Intents
import SwiftData
import UIKit
import UserNotifications
import XCTest

@testable import BARKBELL

/// TASK-014: the coach texts you (Part A), icon unlocks are a moment (Part C), the widget's poke reactions (Part D).
@MainActor final class CoachMessageTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }
    private func suite() throws -> UserDefaults { try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)) }

    /// A small PNG standing in for the cropped faces (the art itself is not in version control).
    private static let png: Data = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { ctx in
        UIColor.systemYellow.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    }

    /// A round of three nudges: two early/late ones and the last call.
    private func round(from day: Int) -> [TrainingReminder] {
        [.init(at: date(day, 17, 30), level: .early, days: 1), .init(at: date(day + 1, 17, 30), level: .late, days: 2),
         .init(at: date(day + 2, 17, 30), level: .last, days: 3)]
    }

    private func scheduler(_ plan: [TrainingReminder], tier: Tier = .drill, defaults: UserDefaults,
                           messenger: CoachMessenger) throws -> (ReminderScheduler, ReminderSchedulerTests.Fake) {
        let pack = try XCTUnwrap(LocalCoachState.pack)
        let fake = ReminderSchedulerTests.Fake()
        let service = ReminderScheduler(centre: fake, calendar: calendar, pack: pack, defaults: defaults) {
            NudgeInput(plan: plan, coach: .roxie, tier: tier, language: .en, address: .neutral, voice: false)
        }
        service.messenger = messenger
        return (service, fake)
    }

    // MARK: Part A

    func testNudgeIsAMessageFromTheCoach() async throws {
        var intents: [INSendMessageIntent] = []
        var faces: [String] = []
        let messenger = CoachMessenger(capability: true, apply: { content, intent in
            intents.append(intent)
            return content
        }, avatar: { name in faces.append(name); return Self.png })
        let (service, fake) = try scheduler(round(from: 30), defaults: try suite(), messenger: messenger)
        await service.reschedule()
        let requests = fake.requests.values.sorted { $0.identifier < $1.identifier }
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(intents.count, 3)
        // The avatar follows the round: first impatient, second shout, the last call waiting.
        XCTAssertEqual(faces, ["msg_roxie_impatient", "msg_roxie_shout", "msg_roxie_waiting"])
        XCTAssertEqual(requests.map { $0.content.userInfo["mood"] as? String }, ["impatient", "shout", "waiting"])
        let pack = try XCTUnwrap(LocalCoachState.pack)
        for (request, intent) in zip(requests, intents) {
            let content = request.content
            // The sender is the coach, by name, with a face; one conversation per coach.
            XCTAssertEqual(intent.sender?.displayName, "Roxie")
            XCTAssertNotNil(intent.sender?.image)
            XCTAssertFalse(intent.sender?.isMe ?? true)
            XCTAssertEqual(intent.conversationIdentifier, "barkbell.coach.roxie")
            // The body is the bare line: exactly the delivered line, nothing around it.
            let id = try XCTUnwrap(content.userInfo["lineID"] as? String)
            let line = try XCTUnwrap(pack.lines.first { $0.id == id })
            let days = try XCTUnwrap(content.userInfo["days"] as? Int)
            XCTAssertEqual(content.body, line.text[.en].resolve(.neutral).replacingOccurrences(of: "{days}", with: String(days)))
            XCTAssertEqual(intent.content, content.body)
            XCTAssertEqual(content.title, "Roxie")
            XCTAssertEqual(content.subtitle, "")
            // Nothing added around it: no app name, no "Reminder:" label (a coach's own line may say "reminders").
            XCTAssertFalse(content.body.contains("BARKBELL"))
            XCTAssertFalse(content.body.hasPrefix("Reminder"))
            XCTAssertFalse(content.title.contains("BARKBELL") || content.title.contains("Reminder"))
            XCTAssertEqual(content.categoryIdentifier, CoachMessageKind.nudge.category)
            // The message style carries no picture of its own: the face is the sender's avatar.
            XCTAssertTrue(content.attachments.isEmpty)
        }
        // The gentle tier never shouts: its second nudge wears the care face.
        XCTAssertEqual(CoachMood.nudge(index: 1, level: "late", tier: "chill"), .care)
        XCTAssertEqual(CoachMood.nudge(index: 0, level: "late", tier: "savage"), .impatient)
        XCTAssertEqual(CoachMood.forgotten, .care)
        XCTAssertEqual(CoachMood.restOver(overtime: true, tier: "drill"), .shout)
        XCTAssertEqual(CoachMood.restOver(overtime: false, tier: "drill"), .impatient)
    }

    func testFallsBackWithoutCommunicationCapability() async throws {
        let message = CoachMessage(kind: .nudge, coach: "vera", line: "Platform remains reserved.", mood: .waiting,
                                   language: "es")
        // No capability in the build: the ordinary look, never the intent.
        var applied = 0
        let plain = CoachMessenger(capability: false, apply: { content, _ in applied += 1; return content },
                                   avatar: { _ in Self.png })
        let built = await plain.content(message, thread: "barkbell.nudge", userInfo: ["lineID": "x"])
        XCTAssertEqual(built.style, .plain)
        XCTAssertNil(built.intent)
        XCTAssertEqual(applied, 0)
        XCTAssertEqual(built.content.title, "Vera")
        XCTAssertEqual(built.content.body, "Platform remains reserved.")
        XCTAssertEqual(built.content.subtitle, "")
        XCTAssertEqual(built.content.attachments.count, 1, "the mood picture is attached")
        XCTAssertEqual(built.content.categoryIdentifier, CoachMessageKind.nudge.category)
        XCTAssertEqual(built.content.threadIdentifier, "barkbell.nudge")
        XCTAssertEqual(built.content.userInfo["lineID"] as? String, "x")
        XCTAssertEqual(built.content.userInfo["mood"] as? String, "waiting")
        // The capability is declared but iOS refuses the message: the same ordinary look.
        struct Refused: Error {}
        let refused = CoachMessenger(capability: true, apply: { _, _ in throw Refused() }, avatar: { _ in Self.png })
        let fallback = await refused.content(message)
        XCTAssertEqual(fallback.style, .plain)
        XCTAssertNotNil(fallback.intent)
        XCTAssertEqual(fallback.content.title, "Vera")
        XCTAssertEqual(fallback.content.attachments.count, 1)
        // The cropped faces themselves are bundled (all 16) and attach as they are.
        for coach in ["mack", "roxie", "rocco", "vera"] {
            for mood in CoachMood.allCases {
                XCTAssertNotNil(CoachMessenger.bundledAvatar("msg_\(coach)_\(mood.rawValue)"), "\(coach) \(mood)")
            }
        }
        let real = await CoachMessenger(capability: false).content(message)
        XCTAssertEqual(real.content.attachments.count, 1)
        XCTAssertEqual(real.content.attachments.first?.type, "public.png")
        // No picture at all (art missing): still the coach's name and line, no attachment.
        let bare = await CoachMessenger(capability: false, avatar: { _ in nil }).content(message)
        XCTAssertTrue(bare.content.attachments.isEmpty)
        XCTAssertEqual(bare.content.title, "Vera")
        // The unit-test host is a default build: no capability, so tomorrow's install sees the ordinary look.
        XCTAssertFalse(CoachMessenger.buildCarriesCapability)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSUserActivityTypes") as? [String], ["INSendMessageIntent"])
        // The replies are plain actions: the same in both looks.
        let categories = CoachReplies.categories(language: "es")
        let nudge = try XCTUnwrap(categories.first { $0.identifier == CoachMessageKind.nudge.category })
        XCTAssertEqual(nudge.actions.map(\.title), ["Ya voy", "Hoy no"])
    }

    func testNotTodaySilencesTodayOnly() async throws {
        let defaults = try suite()
        let now = date(30, 12)
        let outcome = await CoachReplyCenter.handle(.notToday, userInfo: [:], defaults: defaults, now: now, calendar: calendar)
        XCTAssertEqual(outcome, .silenced(day: calendar.startOfDay(for: now)))
        let silence = NudgeSilence(defaults: defaults, calendar: calendar)
        XCTAssertTrue(silence.isSilenced(date(30, 17, 30)))
        XCTAssertFalse(silence.isSilenced(date(29, 17, 30)))
        XCTAssertFalse(silence.isSilenced(date(31, 17, 30)))
        // Today's nudge is gone; tomorrow's and the last call stay, at the same levels (the day is not excused).
        let (service, fake) = try scheduler(round(from: 30), defaults: defaults,
                                            messenger: CoachMessenger(capability: false, avatar: { _ in nil }))
        await service.reschedule()
        XCTAssertEqual(fake.requests.keys.sorted(), ["barkbell.nudge.2026-12-01", "barkbell.nudge.2026-12-02"])
        XCTAssertEqual(fake.requests["barkbell.nudge.2026-12-01"]?.content.userInfo["level"] as? String, "late")
        XCTAssertEqual(fake.requests["barkbell.nudge.2026-12-02"]?.content.userInfo["level"] as? String, "last")
        // The coach answers the reply once, the next time the app opens (that day or the next).
        XCTAssertTrue(silence.takeAnswer(now: date(30, 20)))
        XCTAssertFalse(silence.takeAnswer(now: date(30, 21)), "answered once")
        silence.silence(at: date(30, 22))
        XCTAssertTrue(silence.takeAnswer(now: date(31, 8)), "the next morning still counts")
        silence.silence(at: date(30, 12))
        XCTAssertFalse(NudgeSilence(defaults: defaults, calendar: calendar).takeAnswer(now: date(30, 12).addingTimeInterval(3 * 86_400)))
        let first = NudgeSilence.answer(coach: "rocco", language: "en", defaults: defaults)
        let second = NudgeSilence.answer(coach: "rocco", language: "en", defaults: defaults)
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(first.hasPrefix("coach.nottoday"), "the answer is in the catalog")
        XCTAssertFalse(NudgeSilence.answer(coach: "vera", language: "es", defaults: defaults).hasPrefix("coach."))
    }

    func testStartNowOpensTodaysWorkout() async throws {
        let defaults = try suite()
        let posted = expectation(forNotification: CoachReplyCenter.openToday, object: nil)
        let outcome = await CoachReplyCenter.handle(.onMyWay, userInfo: [:], defaults: defaults, now: date(30, 17, 31),
                                                    calendar: calendar)
        await fulfillment(of: [posted], timeout: 1)
        XCTAssertEqual(outcome, .openToday)
        XCTAssertTrue(defaults.bool(forKey: CoachReplyCenter.openTodayKey), "a cold launch finds the request")
        // Nothing live: the Train tab with today's workout and its Start key; a live workout or cardio: opened.
        let id = UUID()
        XCTAssertEqual(CoachReplyCenter.todayRoute(active: nil, cardio: false), .train)
        XCTAssertEqual(CoachReplyCenter.todayRoute(active: id, cardio: false), .resume(id))
        XCTAssertEqual(CoachReplyCenter.todayRoute(active: id, cardio: true), .cardio(id))
        // "On my way" brings the app forward; "Not today" stays in the background (from the lock screen).
        let nudge = try XCTUnwrap(CoachReplies.categories(language: "en").first { $0.identifier == CoachMessageKind.nudge.category })
        XCTAssertEqual(nudge.actions.map(\.identifier), [CoachReply.onMyWay.rawValue, CoachReply.notToday.rawValue])
        XCTAssertEqual(nudge.actions.map(\.title), ["On my way", "Not today"])
        XCTAssertTrue(nudge.actions[0].options.contains(.foreground))
        XCTAssertFalse(nudge.actions[1].options.contains(.foreground))
        let rest = try XCTUnwrap(CoachReplies.categories(language: "en").first { $0.identifier == CoachMessageKind.restOver.category })
        XCTAssertEqual(rest.actions.map(\.title), ["+30 s", "On it"])
        let forgotten = try XCTUnwrap(CoachReplies.categories(language: "en").first { $0.identifier == CoachMessageKind.forgotten.category })
        XCTAssertEqual(forgotten.actions.map(\.title), ["Finish it"])
        XCTAssertFalse(forgotten.actions[0].options.contains(.foreground))
    }

    // MARK: Live workout replies

    private final class Clock { var date = Date(timeIntervalSince1970: 1_795_622_400) }
    private struct Gym { let store: TrainingStore; let hub: LiveWorkout; let clock: Clock }

    private func gym() throws -> Gym {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let clock = Clock()
        let cards = try CardStore(container: db, seed: 34, now: { clock.date })
        let store = try TrainingStore(container: db, cards: cards, now: { clock.date })
        var setup = try store.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.weightUnit = "kg"
        setup.trainingDays = Array(1...7)
        setup.cardioPreference = "none"
        store.chooseVenue("home", in: &setup)
        try store.completeSetup(setup)
        let coach = CoachSession(clock: { clock.date }, seed: 7, persist: false)
        let rest = RestSession(coach: coach)
        let hub = LiveWorkout(container: db, sink: RecordingLockSink(), now: { clock.date })
        hub.attach(store: store, rest: rest, coach: coach)
        return Gym(store: store, hub: hub, clock: clock)
    }

    override func tearDown() async throws {
        CoachReplyCenter.workouts = { LiveWorkout.intentTarget }
        UserDefaults.standard.removeObject(forKey: TrainingAppDelegate.pendingKey)
        UserDefaults.standard.removeObject(forKey: "training.rest.system.v1")
    }

    func testFinishItSettlesOnce() async throws {
        let g = try gym()
        CoachReplyCenter.workouts = { g.hub }
        let id = try g.store.startQuick(minutes: 40)
        let row = try XCTUnwrap(g.store.active?.entries.first?.rows.first { !$0.isWarmup && $0.completedAt == nil })
        _ = try g.store.logSet(row.id, kg: row.kg, reps: row.reps, failed: false, confirmTypo: true)
        g.clock.date.addTimeInterval(4 * 3600)
        let info: [AnyHashable: Any] = ["workoutID": id.uuidString]
        let first = await CoachReplyCenter.handle(.finishIt, userInfo: info)
        XCTAssertEqual(first, .finished(id))
        XCTAssertNil(g.store.active, "the workout is settled without opening the app")
        let saved = try XCTUnwrap(try ModelContext(g.store.container).fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == id })
        XCTAssertEqual(saved.outcome, "automatic", "settled as the automatic save does")
        XCTAssertNotNil(saved.endedAt)
        XCTAssertEqual(UserDefaults.standard.string(forKey: TrainingAppDelegate.pendingKey), id.uuidString,
                       "the app opens on its result next time")
        // A second tap (or a tap after the app already settled it) changes nothing.
        let second = await CoachReplyCenter.handle(.finishIt, userInfo: info)
        XCTAssertEqual(second, .nothing)
        let count = try ModelContext(g.store.container).fetchCount(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(count, 1)
        // Another workout live: a stale "Finish it" leaves it alone.
        let next = try g.store.startQuick(minutes: 20)
        let r1 = await CoachReplyCenter.handle(.finishIt, userInfo: info)
        XCTAssertEqual(r1, .nothing)
        XCTAssertEqual(g.store.active?.id, next)
    }

    func testRestRepliesMoveOrEndTheRest() async throws {
        let g = try gym()
        CoachReplyCenter.workouts = { g.hub }
        let id = try g.store.startQuick(minutes: 40)
        let row = try XCTUnwrap(g.store.active?.entries.first?.rows.first { !$0.isWarmup && $0.completedAt == nil })
        _ = try g.store.logSet(row.id, kg: row.kg, reps: row.reps, failed: false, confirmTypo: true)
        let deadline = try XCTUnwrap(g.store.active?.restDeadline)
        // Ten seconds late: "+30 s" gives thirty seconds from the tap, not twenty.
        g.clock.date = deadline.addingTimeInterval(10)
        let info: [AnyHashable: Any] = ["workoutID": id.uuidString]
        let r2 = await CoachReplyCenter.handle(.plus30, userInfo: info)
        XCTAssertEqual(r2, .rest(seconds: 30))
        XCTAssertEqual(g.store.active?.restDeadline, g.clock.date.addingTimeInterval(30))
        let r3 = await CoachReplyCenter.handle(.onIt, userInfo: info)
        XCTAssertEqual(r3, .nextSet)
        XCTAssertNil(g.store.active?.restDeadline)
        // The rest is over: neither reply does anything.
        let r4 = await CoachReplyCenter.handle(.plus30, userInfo: info)
        XCTAssertEqual(r4, .nothing)
        let r5 = await CoachReplyCenter.handle(.onIt, userInfo: info)
        XCTAssertEqual(r5, .nothing)
    }

    func testNoNudgeUnderShieldOrRestDay() async throws {
        let now = date(30, 9)
        // Shield up through Wednesday: nothing until Thursday; rest days and a done day never get one.
        let shielded = reminderPlan(now: now, calendar: calendar, trainingDays: Set(1...7), missed: 0, completedToday: false,
                                    shieldUntil: date(32, 12), notifications: true, restDays: [], fireMinute: 1050)
        XCTAssertFalse(shielded.isEmpty)
        XCTAssertTrue(shielded.allSatisfy { $0.at > date(32, 23, 59) }, "nothing while the shield is up")
        let open = reminderPlan(now: now, calendar: calendar, trainingDays: Set(1...7), missed: 0, completedToday: false,
                                shieldUntil: .distantFuture, notifications: true, restDays: [], fireMinute: 1050)
        XCTAssertTrue(open.isEmpty)
        let rest = Set((0..<14).map { calendar.startOfDay(for: now.addingTimeInterval(Double($0) * 86_400)) })
        XCTAssertTrue(reminderPlan(now: now, calendar: calendar, trainingDays: Set(1...7), missed: 0, completedToday: false,
                                   shieldUntil: nil, notifications: true, restDays: rest, fireMinute: 1050).isEmpty)
        let plan = reminderPlan(now: now, calendar: calendar, trainingDays: [1], missed: 0, completedToday: true,
                                shieldUntil: nil, notifications: true, restDays: [], fireMinute: 1050)
        XCTAssertFalse(plan.contains { calendar.isDate($0.at, inSameDayAs: now) }, "done today")
        // The scheduler with the new message categories still sends nothing for an empty plan, and at most three.
        let (empty, none) = try scheduler(open, defaults: try suite(), messenger: CoachMessenger(capability: false, avatar: { _ in nil }))
        await empty.reschedule()
        XCTAssertTrue(none.requests.isEmpty)
        let week = reminderPlan(now: now, calendar: calendar, trainingDays: Set(1...7), missed: 0, completedToday: false,
                                shieldUntil: nil, notifications: true, restDays: [], fireMinute: 1050)
        let (full, sent) = try scheduler(week, defaults: try suite(), messenger: CoachMessenger(capability: false, avatar: { _ in nil }))
        await full.reschedule()
        XCTAssertEqual(sent.requests.count, 3)
        XCTAssertTrue(sent.requests.values.allSatisfy { $0.content.categoryIdentifier == CoachMessageKind.nudge.category })
        XCTAssertEqual(Set(sent.requests.values.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents.day }).count,
                       3, "one a day")
    }

    // MARK: Part C

    func testIconUnlockShownOnce() async throws {
        let defaults = try suite()
        let seen = AppIconSeen(defaults: defaults)
        // The first look ever records what is already earned: no party for a streak someone arrived with.
        XCTAssertNil(AppIconUnlocks.due(AppIconFacts(longestStreak: 40), seen: seen))
        XCTAssertEqual(seen.seen, Set(["main", "blackout", "limedog", "day7", "day30"]))
        // A 100-day streak later: that icon is due, once.
        let facts = AppIconFacts(longestStreak: 100)
        XCTAssertEqual(AppIconUnlocks.due(facts, seen: seen), .day100)
        var courtesy = CourtesyFacts(now: date(30, 9), calendar: calendar)
        courtesy.pactSignedAt = date(1, 9)
        courtesy.iconUnlockDue = AppIconUnlocks.due(facts, seen: seen)?.rawValue
        let queue = CourtesyQueue(defaults: defaults, config: CourtesyConfig(supportEmail: "", appStoreID: ""), whatsNew: .bundled)
        let moment = try XCTUnwrap(CourtesyRules.decide(queue.state, courtesy))
        XCTAssertEqual(moment, .iconUnlock("day100"))
        queue.present(moment, courtesy)
        XCTAssertEqual(queue.current, .iconUnlock("day100"))
        queue.close()
        XCTAssertNil(AppIconUnlocks.due(facts, seen: seen), "once per icon, ever")
        XCTAssertFalse(seen.hasNew(AppIconChoice.allCases.filter { $0.unlocked(by: facts) }), "no Settings sticker either")
        // A legendary card next: its own moment; free icons never are one.
        XCTAssertEqual(AppIconUnlocks.due(AppIconFacts(longestStreak: 100, legendary: true), seen: seen), .legendary)
        XCTAssertFalse(AppIconChoice.blackout.earned)
        XCTAssertTrue(AppIconChoice.perfectMonth.earned)
        // The moment is a "happy" one: allowed right after a result closes, ahead of milestones.
        courtesy.place = .resultClosed
        XCTAssertEqual(CourtesyRules.due(CourtesyState(), courtesy).first, .iconUnlock("day100"))
        // Its copy exists in both languages.
        for language in ["en", "es"] {
            let copy = TrainingCopy(locale: TrainingNumber.appLocale(for: language))
            for icon in AppIconChoice.allCases where icon.earned {
                XCTAssertFalse(copy.text("courtesy.icon.line." + icon.rawValue).hasPrefix("courtesy."), icon.rawValue)
            }
            XCTAssertFalse(copy.text("courtesy.icon.wear").hasPrefix("courtesy."))
        }
    }

    // MARK: Part D

    func testPokeHasFourReactionsPerMood() throws {
        for mood in WidgetMood.allCases where mood != .invite {
            for tier in ["chill", "savage"] {
                var looks: [String] = []
                for count in 1...8 {
                    var state = CoachWidgetState(mood: mood, coach: "mack", tier: tier, language: "en",
                                                 localeIdentifier: "en_US", streak: 3, missed: 2)
                    state.poked = true
                    state.pokeCount = count
                    let look = WidgetLook(state: state)
                    looks.append(look.pose + "|" + look.sticker)
                    if tier == "chill" { XCTAssertNotEqual(look.pose, "shout", "the gentle tier never shouts") }
                }
                XCTAssertEqual(Set(looks.prefix(4)).count, 4, "\(mood) \(tier): four reactions")
                XCTAssertEqual(Array(looks.prefix(4)), Array(looks.suffix(4)), "then they come round again")
                for i in 1..<looks.count { XCTAssertNotEqual(looks[i], looks[i - 1], "\(mood) \(tier) repeats at once") }
            }
        }
        // The invitation shows the coaches, not the dog.
        let invite = CoachWidgetState(mood: .invite, coach: "mack", tier: "chill", language: "en", localeIdentifier: "en_US",
                                      streak: 0, missed: 0)
        XCTAssertEqual(WidgetLook(state: invite).glyph, .four)
        XCTAssertNotNil(UIImage(named: WidgetArt.inviteCoaches), "the four-coach art is bundled")
    }
}
