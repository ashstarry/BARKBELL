// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import Foundation
import SwiftData
import UIKit
import UserNotifications

@MainActor protocol NudgeCentre {
    func permitted() async -> Bool
    func pending() async -> [UNNotificationRequest]
    func remove(_ ids: [String])
    func add(_ request: UNNotificationRequest) async throws
}

struct SystemNudgeCentre: NudgeCentre {
    let centre = UNUserNotificationCenter.current()
    func permitted() async -> Bool {
        let status = await centre.notificationSettings().authorizationStatus
        return [.authorized,.provisional,.ephemeral].contains(status)
    }
    func pending() async -> [UNNotificationRequest] { await centre.pendingNotificationRequests() }
    func remove(_ ids: [String]) { centre.removePendingNotificationRequests(withIdentifiers:ids) }
    func add(_ request: UNNotificationRequest) async throws { try await centre.add(request) }
}

struct NudgeInput: Equatable {
    var plan: [TrainingReminder]
    var weekdays: Set<Int> = []
    var shieldFrom: Date?
    var shieldThrough: Date?
    var coach: Coach, tier: Tier, language: Language, address: Address
    /// Settings › Sound › Coach voice. Off: the nudge uses the system's default sound, not the coach's clip.
    var voice = true
}

@MainActor final class ReminderScheduler {
    private let centre: any NudgeCentre, calendar: Calendar, defaults: UserDefaults
    private let input: () throws -> NudgeInput
    private let pack: LinePack
    private lazy var seed = try? LinePack.seed()
    private var generation = 0
    private var tail: Task<Void,Never>?
    private(set) var details: [String] = []
    private var scheduled: [UNNotificationRequest] = []
    /// The texts behind `scheduled` (TASK-014): the debug send builds its own content from them, because iOS moves an
    /// attached picture into its store when a request is added.
    private var messages: [CoachMessage] = []
    /// Builds each nudge as a text from the coach (TASK-014 Part A).
    var messenger = CoachMessenger()
    init(centre: any NudgeCentre, calendar: Calendar, pack: LinePack, defaults: UserDefaults,
         input: @escaping () throws -> NudgeInput) {
        self.centre = centre; self.calendar = calendar; self.pack = pack; self.input = input; self.defaults = defaults
    }
    func reschedule() async {
        generation += 1
        let revision = generation, previous = tail
        let task = Task { @MainActor in
            await previous?.value
            guard revision == generation else { return }
            await replace()
        }
        tail = task
        await task.value
    }
    private func replace() async {
        let ids = await centre.pending().map(\.identifier).filter { $0.hasPrefix("barkbell.nudge.") }
        centre.remove(ids)
        details = []; scheduled = []; messages = []
        guard await centre.permitted(), let data = try? input(), !data.plan.isEmpty else { return }
        // TASK-014: "Not today" silences the rest of that day (the round itself does not move: the day is not excused).
        let silence = NudgeSilence(defaults: defaults, calendar: calendar)
        var settings = CoachSettings()
        settings.coach = data.coach; settings.tier = data.tier
        settings.language = data.language; settings.address = data.address
        var director = CoachDirector(pack:pack,settings:settings,clock:AppClock.now,random:SystemRandomNumberGenerator())
        var fallback = seed.map { CoachDirector(pack:$0,settings:settings,clock:AppClock.now,random:SystemRandomNumberGenerator()) }
        for (index,row) in data.plan.enumerated() where !silence.isSilenced(row.at) {
            guard let moment = director.reminder(level:row.level,days:row.days) ?? fallback?.reminder(level:row.level,days:row.days) else { continue }
            var date = calendar.dateComponents([.year,.month,.day,.hour,.minute],from:AppClock.real(row.at))
            date.timeZone = calendar.timeZone
            let id = String(format:"barkbell.nudge.%04d-%02d-%02d",date.year!,date.month!,date.day!)
            var info: [AnyHashable: Any] = ["lineID":moment.line.id,"level":row.level.rawValue,"days":row.days]
            let sound = data.voice ? RestNotifications.nextSound(coach:data.coach.rawValue,key:"nudge",language:data.language.rawValue,defaults:defaults,slot:index) : nil
            if let sound { info["soundName"] = sound }
            let message = CoachMessage(kind:.nudge,coach:data.coach.rawValue,line:moment.text,
                                       mood:.nudge(index:index,level:row.level.rawValue,tier:data.tier.rawValue),
                                       language:data.language.rawValue)
            let content = await messenger.content(message,thread:"barkbell.nudge",userInfo:info,
                                                  sound:sound.map { UNNotificationSound(named:.init(rawValue:$0)) } ?? .default).content
            let request = UNNotificationRequest(identifier:id,content:content,trigger:UNCalendarNotificationTrigger(dateMatching:date,repeats:false))
            do {
                try await centre.add(request)
                scheduled.append(request); messages.append(message)
                details.append("\(id.suffix(10)) \(String(format:"%02d:%02d",date.hour!,date.minute!)) \(row.level.rawValue) \(row.days) \(moment.line.id)")
            } catch { continue }
        }
    }
    func debugSend() async throws -> String {
        await reschedule()
        guard let first = scheduled.first, let message = messages.first else { return "Empty reminder plan" }
        let content = await messenger.content(message,thread:"barkbell.nudge",userInfo:first.content.userInfo,
                                              sound:first.content.sound).content
        try await centre.add(UNNotificationRequest(identifier:"barkbell.nudge.debug",content:content,
                                                   trigger:UNTimeIntervalNotificationTrigger(timeInterval:5,repeats:false)))
        return "In 5 s: \(first.content.title) · \(first.content.body)"
    }
}
