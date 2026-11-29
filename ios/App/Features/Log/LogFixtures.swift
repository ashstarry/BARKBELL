// SPDX-License-Identifier: AGPL-3.0-only
// TASK-019: screen fixtures exist only in Debug and in the admin build (never in the normal Release app).
#if DEBUG || BARKBELL_ADMIN
import DesignSystem
import SwiftUI

/// Screen fixtures for the LOG tab (DEBUG only: ShellRoot honours `-ui-fixture log.<state>` through
/// `PlanFixture.view`). The real `LogSurface` and `BBTabBar` with the mockup's November (`b5_plan_log.html` phone 2;
/// November 2026 starts on a Sunday, so the grid matches the mockup, plus the 29th and 30th in a fifth row).
///
/// SEAM: everything here is fixture data (marks, the selected day, the dropped card, the coach line).
struct LogFixture: View {
    enum State: String, CaseIterable {
        /// b5_plan_log.html: the 24th (a record) selected.
        case `default`
        /// Designed: the missed 10th selected.
        case missed
        /// Designed: a Rest Shield day selected.
        case shield
        /// Designed: today trained and selected (tick in the today square), all four weeks still clean.
        case today
        /// Designed: a new month with nothing logged yet.
        case empty
        /// Robustness: a long session name, three facts and a long coach line.
        case long
        /// One-pack rule: a 3-card workout pack and a gold record pack, both opened ("+4 more").
        case opened
        /// One-pack rule: a 2-card workout pack opened, the gold record pack still waiting to be opened.
        case waiting
        /// Day ledger: a made-up day (the 9th, made up on the 10th) selected, an unwell day, a shield, a missed day,
        /// an imported workout; the month broken by the miss.
        case ledger
        /// An imported workout with no known length selected: the "Imported" sticker, no duration.
        case imported
        /// A workout finished with sets filled in from the plan: "5 logged · 7 by plan".
        case byPlan
        /// The month clean so far with 9 training days (on track for the Gold Pack).
        case clean
        /// TASK-026 worst case for one screen: a six-row month (May 2026 starts on a Friday), a record day with a
        /// two-line session name, three facts, the Details sticker and Mack's real greeting (two lines).
        case tall
        /// TASK-026: two workouts on the selected day (the Details keys stay a list).
        case twice
        /// TASK-028 B2 (mock-up `b12_log.png`, middle): set up on Thursday the 26th, nothing logged yet: no squares
        /// before the 26th, the chalk note across the three blank rows, the faint bolt on Friday the 27th.
        case firstLate
        /// TASK-028 B2: set up on Monday the 9th: one whole blank row, so the one-line note.
        case firstRow
        /// TASK-028 B2: set up on Monday the 2nd: no whole blank row above today's, so no note.
        case firstSecond
        /// TASK-028 B2: set up on Monday the 23rd, trained on the 23rd and 25th: no note, the 1st–22nd stay numbers.
        case firstDone
        /// TASK-028 B1: September 2023, 36 months back, the back arrow dimmed; the longest month name, 15 tallies.
        case limit
    }
    let state: State
    @Environment(\.locale) private var locale
    @SwiftUI.State private var tab: BBTab = .log

    private var spanish: Bool { locale.language.languageCode?.identifier == "es" }
    private var copy: TrainingCopy { TrainingCopy(locale: locale) }

    /// TASK-028 B2: the first-month fixtures' first day, today and next training day (the plan trains Mon / Wed / Fri).
    private var firstMonth: (first: Int, today: Int, next: Int)? {
        switch state {
        case .firstLate: (26, 26, 27)
        case .firstRow: (9, 9, 11)
        case .firstSecond: (2, 2, 4)
        case .firstDone: (23, 26, 27)
        default: nil
        }
    }

    var model: LogModel {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let tall = state == .tall, limit = state == .limit
        let first = calendar.date(from: DateComponents(year: limit ? 2023 : 2026, month: tall ? 5 : limit ? 9 : 11, day: 1)) ?? .now
        var k: [Int: BBCalendarDay.Kind] = [
            2: .trained, 3: .trained, 5: .record, 6: .trained, 7: .cardio, 9: .trained, 10: .missed, 12: .trained,
            13: .record, 14: .cardio, 16: .shield, 17: .shield, 19: .trained, 20: .trained, 21: .cardio, 23: .trained,
            24: .record, 26: .today(trained: state == .today || state == .clean),
        ]
        switch state {
        case .ledger, .imported:
            // The 9th was missed and made up on the 10th; the 18th ended unwell (shield mark); the 4th holds a
            // workout imported from another app; the 12th is missed.
            k[9] = .madeUp; k[10] = .trained; k[12] = .missed; k[18] = .shield; k[4] = .trained
        case .clean, .today:
            // All four weeks clean: the 10th was made up on the 11th (the old `today` drew it missed).
            k[10] = .madeUp; k[11] = .trained
        case .limit:
            // September 2023, all of it past: Mon / Wed / Fri trained, two records, two cardio days (15 logged).
            k = [1: .trained, 4: .trained, 6: .trained, 8: .trained, 9: .cardio, 11: .trained, 13: .record, 15: .trained,
                 18: .trained, 20: .trained, 22: .trained, 23: .cardio, 25: .trained, 27: .record, 29: .trained]
        case .firstDone: k = [23: .trained, 25: .trained]
        default: break
        }
        let empty = state == .empty || (firstMonth != nil && state != .firstDone)
        let today = limit ? 31 : firstMonth?.today ?? 26
        let days = (1...(tall ? 31 : 30)).map { n -> LogModel.Day in
            let date = calendar.date(byAdding: .day, value: n - 1, to: first) ?? first
            var kind: BBCalendarDay.Kind = empty ? (n == today ? .today(trained: false) : n < today ? .rest : .future)
                : k[n] ?? (n < today ? .rest : .future)
            if state == .firstDone, n == today { kind = .today(trained: false) }
            if state == .missed, n == 10 { return LogModel.Day(number: n, date: date, kind: kind, spoken: copy.text("log.legend.missed")) }
            return LogModel.Day(number: n, date: date, kind: kind, spoken: "",
                                beforeStart: firstMonth.map { n < $0.first } ?? false, nextTraining: firstMonth?.next == n)
        }
        let selected: Int? = switch state {
        case .default, .long, .opened, .waiting, .byPlan, .tall, .twice: 24
        case .ledger: 9
        case .imported: 4
        case .clean: 26
        case .missed: 10
        case .shield: 16
        case .today: 26
        case .empty: 26
        case .firstLate, .firstRow, .firstSecond: firstMonth?.today
        case .firstDone: 25
        case .limit: 13
        }
        let es = spanish
        let detail: LogModel.Detail = switch state {
        case .default, .twice:
            LogModel.Detail(tag: es ? "MAR 24 NOV" : "TUE NOV 24", length: "52 MIN",
                            title: es ? "Superior A: banca y remos" : "Upper A: Bench & Rows",
                            facts: [(copy.text("log.detail.record"), es ? "Banca 195 × 8" : "Bench 195 × 8"),
                                    (copy.text("log.detail.dropped"), es ? "Alfa del Hierro" : "Barkbell Alpha")],
                            note: nil, card: Image("card_001_barkbell_alpha"))
        case .long, .tall:
            LogModel.Detail(tag: es ? "MAR 24 NOV" : "TUE NOV 24", length: "1:48",
                            title: es ? "Cuerpo completo C: peso muerto rumano y press inclinado con mancuernas"
                                : "Full Body C: Romanian Deadlift & Incline Dumbbell Press",
                            facts: [(copy.text("log.detail.record"), es ? "Peso muerto rumano con barra 245 × 6" : "Barbell Romanian Deadlift 245 × 6"),
                                    (copy.text("log.detail.dropped"), es ? "Excavador de Peso Muerto" : "Deadlift Gravedigger"),
                                    (copy.text("log.detail.cardio"), "20 MIN")],
                            note: nil, card: Image("card_030_deadlift_gravedigger"))
        case .opened, .waiting:
            LogModel.Detail(tag: es ? "MAR 24 NOV" : "TUE NOV 24", length: "52 MIN",
                            title: es ? "Superior A: banca y remos" : "Upper A: Bench & Rows",
                            facts: [(copy.text("log.detail.record"), es ? "Banca 195 × 8" : "Bench 195 × 8")]
                                + (drops.line(copy).map { [(copy.text("log.detail.dropped"), $0)] } ?? []),
                            note: nil, card: drops.picture)
        case .ledger:
            LogModel.Detail(tag: es ? "LUN 9 NOV" : "MON NOV 9", length: nil, title: nil, facts: [],
                            note: copy.text("log.day.madeUp"), card: nil)
        case .imported:
            LogModel.Detail(tag: es ? "MIÉ 4 NOV" : "WED NOV 4", length: nil,
                            title: es ? "Pierna pesada" : "Heavy legs",
                            facts: [(copy.text("log.detail.record"), es ? "Sentadilla con barra 225 × 5" : "Barbell full squat 225 × 5")],
                            note: String(format: copy.text("%lld sets logged"), locale: locale, 15), card: nil,
                            sticker: copy.text("log.detail.imported"))
        case .byPlan:
            LogModel.Detail(tag: es ? "MAR 24 NOV" : "TUE NOV 24", length: "41 MIN",
                            title: es ? "Superior A: banca y remos" : "Upper A: Bench & Rows",
                            facts: [(copy.text("log.detail.dropped"), es ? "Alfa del Hierro" : "Barkbell Alpha")],
                            note: copy.text("%@ logged · %@ by plan", "5", "7"), card: Image("card_001_barkbell_alpha"))
        case .missed:
            LogModel.Detail(tag: es ? "MAR 10 NOV" : "TUE NOV 10", length: nil, title: es ? "Superior A: banca y remos" : "Upper A: Bench & Rows",
                            facts: [], note: copy.text("No workout logged."), card: nil)
        case .shield:
            LogModel.Detail(tag: es ? "LUN 16 NOV" : "MON NOV 16", length: nil, title: nil, facts: [],
                            note: copy.text("Rest Shield"), card: nil)
        case .today, .clean:
            LogModel.Detail(tag: es ? "JUE 26 NOV" : "THU NOV 26", length: "50 MIN",
                            title: es ? "Inferior A: sentadilla y empuje" : "Lower A: Squat & Thrust",
                            facts: [], note: String(format: copy.text("%lld sets logged"), locale: locale, 18), card: nil)
        case .empty:
            LogModel.Detail(tag: es ? "JUE 26 NOV" : "THU NOV 26", length: nil, title: nil, facts: [],
                            note: copy.text("empty.log.calendar"), card: nil)
        case .firstLate, .firstRow, .firstSecond:
            LogModel.Detail(tag: (calendar.date(byAdding: .day, value: today - 1, to: first) ?? first)
                                .formatted(.dateTime.locale(locale).weekday(.abbreviated).month(.abbreviated).day())
                                .uppercased(with: locale).replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ""),
                            length: nil, title: nil, facts: [],
                            note: copy.text("empty.log.calendar"), card: nil)
        case .firstDone:
            LogModel.Detail(tag: es ? "MIÉ 25 NOV" : "WED NOV 25", length: "47 MIN",
                            title: es ? "Superior A: banca y remos" : "Upper A: Bench & Rows",
                            facts: [(copy.text("log.detail.dropped"), es ? "Alfa del Hierro" : "Barkbell Alpha")],
                            note: nil, card: Image("card_001_barkbell_alpha"))
        case .limit:
            LogModel.Detail(tag: es ? "MIÉ 13 SEP" : "WED SEP 13", length: "52 MIN",
                            title: es ? "Superior A: banca y remos" : "Upper A: Bench & Rows",
                            facts: [(copy.text("log.detail.record"), es ? "Banca 185 × 8" : "Bench 185 × 8"),
                                    (copy.text("log.detail.dropped"), es ? "Alfa del Hierro" : "Barkbell Alpha")],
                            note: nil, card: Image("card_001_barkbell_alpha"))
        }
        let line: String = switch state {
        case .default, .missed, .opened, .waiting, .byPlan, .twice: es ? "Un desliz, el día 10. Lo conté." : "One slip, on the 10th. I counted."
        case .ledger, .imported: es ? "Faltaste el 9 y lo pagaste el 10. El 12, no. Lo conté." : "Missed the 9th, paid it back on the 10th. The 12th, not so much. I counted."
        case .clean: es ? "Ni una falta este mes. Sigue así y el oro es tuyo." : "Not one miss this month. Keep it that way and the gold's yours."
        case .shield: es ? "Escudo arriba. Descansaste de verdad. Bien." : "Shield up. You actually rested. Good."
        case .today: es ? "Cuatro de cuatro hasta ahora. No lo arruines el lunes." : "Four for four so far. Don't blow it on Monday."
        case .empty: es ? "Calendario en blanco. Mi favorito. Ensúcialo." : "Blank calendar. My favourite. Mess it up."
        case .tall, .firstLate, .firstRow, .firstSecond, .firstDone, .limit: copy.text(PlanScreen.greetingKey("mack"))
        case .long: es ? "Un desliz, el día 10. Lo conté. Diciembre lo quiero limpio: cuatro semanas, cero excusas, cero bancos ocupados con el celular."
            : "One slip, on the 10th. I counted. December I want clean: four weeks, zero excuses, zero benches held hostage by a phone."
        }
        // The first month: weeks before today's clean, today's now, later ones still to come.
        let todayRow = min(3, (today - 1) / 7)
        let pips: [(BBWeekPip.Kind, Int)] = switch state {
        case .firstLate, .firstRow, .firstSecond, .firstDone:
            (0..<4).map { ($0 < todayRow ? .clean : $0 == todayRow ? .now : .later, $0 + 1) }
        case .limit: [(.clean, 1), (.clean, 2), (.clean, 3), (.clean, 4)]
        case .empty: [(.clean, 1), (.clean, 2), (.clean, 3), (.now, 4)]
        case .today, .clean: [(.clean, 1), (.clean, 2), (.clean, 3), (.now, 4)]
        default: [(.clean, 1), (.missed, 2), (.clean, 3), (.now, 4)]
        }
        // The caption the screen derives from `monthProgress(for:)` (`LogModel.perfectLine`), here with its numbers.
        let perfect: String = switch state {
        case .empty, .firstLate, .firstRow, .firstSecond: String(format: copy.text("log.perfect_month.progress"), locale: locale, 0)
        case .firstDone: String(format: copy.text("log.perfect_month.progress"), locale: locale, 2)
        case .limit: String(format: copy.text("log.perfect_month.done"), locale: locale, 15)
        case .today, .clean: String(format: copy.text("log.perfect_month.on_track"), locale: locale, state == .clean ? 16 : 15)
        default: copy.text("log.perfect_month.broken")
        }
        // The finished workouts of the selected day (the Details sticker, or keys when there are two).
        let upper = LogModel.Workout(id: UUID(uuidString: "00000000-0000-0000-0000-000000000024")!,
                                     title: es ? "Superior A: banca y remos" : "Upper A: Bench & Rows", meta: "52 MIN · 6:42 PM")
        let cardio = LogModel.Workout(id: UUID(uuidString: "00000000-0000-0000-0000-000000000025")!,
                                      title: es ? "Solo cardio" : "Cardio only", meta: "20 MIN · 7:50 PM")
        let workouts: [LogModel.Workout] = switch state {
        case .missed, .shield, .empty, .ledger, .firstLate, .firstRow, .firstSecond: []
        case .twice: [upper, cardio]
        default: [upper]
        }
        return LogModel(
            month: tall ? (es ? "MAYO" : "MAY") : limit ? (es ? "SEPTIEMBRE" : "SEPTEMBER") : es ? "NOVIEMBRE" : "NOVEMBER",
            year: limit ? "2023" : "2026",
            trained: empty ? 0 : state == .firstDone ? 2 : state == .today || limit ? 15 : state == .clean ? 16 : 14,
            canGoBack: !limit, canGoForward: limit,
            weekdays: es ? ["D", "L", "M", "X", "J", "V", "S"] : ["S", "M", "T", "W", "T", "F", "S"],
            leading: tall || limit ? 5 : 0, days: days, selected: selected, pips: pips,
            perfect: perfect, detail: detail, coachID: "mack", line: line, workouts: workouts,
            dayOne: firstMonth != nil && state != .firstDone)
    }

    /// The day's packs (fixture data; names as the card catalogue spells them).
    private var drops: LogDrops {
        let es = spanish
        func card(_ en: String, _ sp: String) -> String { es ? sp : en }
        let workout = state == .opened
            ? [card("Squat Titan", "Titán de la Sentadilla"), card("Empty Bar Rookie", "Novato de Barra Vacía"),
               card("Warmup Strider", "Paso de Entrada")]
            : [card("Glute Valkyrie", "Valquiria del Empuje"), card("Empty Bar Rookie", "Novato de Barra Vacía")]
        let gold = [card("Barkbell Alpha", "Alfa del Hierro"), card("Glute Valkyrie", "Valquiria del Empuje"),
                    card("Zone-2 Cruiser", "Crucero de Zona Dos")]
        return LogDrops(packs: [
            .init(opened: true, names: workout, art: state == .opened ? "card_002_squat_titan" : "card_009_glute_valkyrie"),
            state == .opened ? .init(opened: true, names: gold, art: "card_001_barkbell_alpha")
                : .init(opened: false, names: [], art: nil),
        ])
    }

    var body: some View {
        let page = VStack(spacing: 0) {
            LogSurface(model: model, actions: LogActions())
            BBTabBar(selection: $tab)
        }
        return PlanLogFixtureFrame { page }.accessibilityIdentifier("fixture.log." + state.rawValue)
    }
}
#endif
