// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Fixed snapshots for every widget state: the widget gallery's sample, the unit tests' renders and the
/// DEBUG `-widget-fixture <name>` launch argument that puts a state on the simulator's real widgets.
/// The week: Monday / Wednesday / Friday training ("Lower body B", "Upper body A", "Lower body A"), usual start 17:30,
/// "today" is Wednesday 25 November 2026 in the current time zone.
enum WidgetFixtures {
    enum Kind: String, CaseIterable, Sendable {
        case calm, impatient, furious, done, rest, shield, care, absent1, absent4, absent8, invite, poked
    }

    static func calendar() -> Calendar { Calendar.current }
    static func day(_ d: Int, _ calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: d))!
    }
    static func at(_ d: Int, _ h: Int, _ m: Int = 0, _ calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: m))!
    }

    /// The moment each fixture is looked at.
    static func moment(_ kind: Kind) -> Date {
        switch kind {
        case .calm, .poked: at(25, 9)
        case .impatient: at(25, 16, 10)
        case .furious: at(25, 21, 30)
        case .done: at(25, 19, 40)
        case .rest: at(26, 11)
        case .shield, .care: at(25, 12)
        case .absent1, .absent4, .absent8: at(25, 10)
        case .invite: at(25, 9)
        }
    }

    static func names(_ language: String) -> [Int: String] {
        language.hasPrefix("es") ? [1: "Tren inferior B", 3: "Tren superior A", 5: "Tren inferior A"]
            : [1: "Lower body B", 3: "Upper body A", 5: "Lower body A"]
    }

    static func snapshot(_ kind: Kind, coach: String = "mack", tier: String = "drill", language: String = "en",
                         lines: [String: [String]]? = nil, calendar: Calendar = .current) -> CoachWidgetSnapshot {
        if kind == .invite {
            var s = CoachWidgetSnapshot.invitation(preferred: [language])
            s.coach = coach
            return s
        }
        let es = language.hasPrefix("es")
        let planner = WidgetPlanner(CoachWidgetSnapshot(onboarded: true, coach: coach, tier: tier, language: language,
                                                   localeIdentifier: es ? "es_US" : "en_US"), calendar: calendar)
        var s = CoachWidgetSnapshot(onboarded: true, coach: coach, tier: tier, language: language,
                               localeIdentifier: es ? "es_US" : "en_US")
        s.startMinute = 17 * 60 + 30
        s.weekly = names(language)
        s.lines = lines ?? sampleLines(language)
        s.firstDay = planner.key(day(1, calendar))
        // The last finished training day before "today" (the 25th).
        let lastFinish: Int = switch kind {
        case .absent1: 20
        case .absent4: 13
        case .absent8: 4
        case .rest: 25
        default: 23
        }
        var finishes: [CoachWidgetSnapshot.Finish] = []
        for d in 1...25 {
            let date = day(d, calendar)
            let iso = (calendar.component(.weekday, from: date) + 5) % 7 + 1
            let row = CoachWidgetSnapshot.Day(date: planner.key(date), kind: s.weekly[iso] == nil ? .rest : .training,
                                         name: s.weekly[iso])
            s.days.append(row)
            if row.kind == .training, d <= lastFinish { finishes.append(.init(at: at(d, 18, 40, calendar))) }
        }
        for d in 26...30 {
            let date = day(d, calendar)
            let iso = (calendar.component(.weekday, from: date) + 5) % 7 + 1
            s.days.append(.init(date: planner.key(date), kind: s.weekly[iso] == nil ? .rest : .training, name: s.weekly[iso]))
        }
        s.streak = 13
        s.streakThrough = planner.key(day(lastFinish, calendar))
        switch kind {
        case .done: finishes.append(.init(at: at(25, 18, 55, calendar)))
        case .care: finishes.append(.init(at: at(25, 10, 5, calendar), unwell: true))
        case .shield:
            s.shieldFrom = planner.key(day(24, calendar))
            s.shieldThrough = planner.key(day(27, calendar))
        default: break
        }
        s.finishes = finishes
        return s
    }

    static func poke(_ kind: Kind) -> WidgetPlanner.Poke? {
        kind == .poked ? .init(at: moment(kind).addingTimeInterval(-60), count: 1) : nil
    }

    static func state(_ kind: Kind, coach: String = "mack", tier: String = "drill", language: String = "en",
                      lines: [String: [String]]? = nil, calendar: Calendar = .current) -> CoachWidgetState {
        WidgetPlanner(snapshot(kind, coach: coach, tier: tier, language: language, lines: lines, calendar: calendar),
                      calendar: calendar, poke: poke(kind)).state(at: moment(kind))
    }

    /// Delivered lines (Mack · DRILL, `season1-mack.json`) for the gallery sample and fixtures without a line pack.
    static func sampleLines(_ language: String) -> [String: [String]] {
        language.hasPrefix("es") ? [
            "morning": ["¡Día de entreno! ¡Aparta tu hora, recluta!", "¡Pase de lista! ¡Hoy espera el fierro!"],
            "afternoon": ["¡Mitad del día fuera: ve al rack!", "¡Libreta en blanco aún, recluta: cumple!"],
            "evening": ["¡Cae la noche! ¡Ponte tenis y levanta!", "¡Último turno para el acero hoy, recluta!"],
            "done": ["¡Tarea cumplida! ¡Come bien y duerme ocho horas!", "¡Tonelaje anotado limpio: en descanso, recluta!"],
            "rest": ["¡Orden de descanso activa! ¡Cero pesas hoy!", "¡Descansa a fondo hoy para empujar mañana!"],
            "shield": ["¡Racha resguardada! ¡Enfócate cien por ciento en sanar!", "¡Escudo firme: recupérate primero, recluta!"],
            "unwell": ["¡Fuera de servicio hoy! ¡Primero tu salud!", "¡Sobres seguros y avisos silenciados: recupérate bien!"],
            "idle": ["¡{days} días fuera! ¡Crecen telarañas, recluta!", "¡La barra junta polvo: repórtate a sala!"],
        ] : [
            "morning": ["Training day! Lock your hour in, recruit!", "Morning roll call! Iron's waiting today!"],
            "afternoon": ["Half the day's gone—hit the rack!", "Clipboard's still blank today, recruit—execute!"],
            "evening": ["Daylight's fading! Suit up and lift!", "Last call for today's iron, recruit!"],
            "done": ["Mission cleared! Refuel and sleep eight hours!", "Tonnage logged clean—at ease, recruit!"],
            "rest": ["Recovery orders active! Zero heavy iron today!", "Rest hard today, charge strong tomorrow!"],
            "shield": ["Streak guarded! Focus fully on recovery!", "Shield locked tight—heal first, recruit!"],
            "unwell": ["Stand down today! Health comes first!", "Packs safe, reminders muted—recover well!"],
            "idle": ["{days} days off! Cobwebs growing, recruit!", "Barbell's collecting dust—report to deck!"],
        ]
    }

    /// The fixture moved so that its moment falls on `now`'s widget day, with the usual start moved so that `now`
    /// sits in the fixture's mood window (for simulator screenshots of the real widgets).
    static func live(_ kind: Kind, _ snapshot: CoachWidgetSnapshot, now: Date = Date(), calendar: Calendar = .current) -> CoachWidgetSnapshot {
        let planner = WidgetPlanner(snapshot, calendar: calendar)
        let shift = calendar.dateComponents([.day], from: planner.moodDay(moment(kind)), to: planner.moodDay(now)).day ?? 0
        func move(_ key: String?) -> String? {
            guard let key else { return nil }
            let p = key.split(separator: "-").compactMap { Int($0) }
            guard p.count == 3, let d = calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])),
                  let moved = calendar.date(byAdding: .day, value: shift, to: d) else { return key }
            return planner.key(moved)
        }
        func move(_ date: Date) -> Date { calendar.date(byAdding: .day, value: shift, to: date) ?? date }
        var s = snapshot
        s.days = s.days.map { .init(date: move($0.date) ?? $0.date, kind: $0.kind, name: $0.name) }
        s.finishes = s.finishes.map { .init(at: move($0.at), unwell: $0.unwell) }
        s.activeSince = s.activeSince.map(move)
        s.firstDay = move(s.firstDay); s.streakThrough = move(s.streakThrough)
        s.shieldFrom = move(s.shieldFrom); s.shieldThrough = move(s.shieldThrough)
        let minute = Int(now.timeIntervalSince(planner.moodDay(now)) / 60)
        switch kind {
        case .calm, .poked, .absent1, .absent4, .absent8: s.startMinute = minute + 180
        case .impatient: s.startMinute = minute
        case .furious: s.startMinute = minute - 180
        default: break
        }
        return s
    }
}
