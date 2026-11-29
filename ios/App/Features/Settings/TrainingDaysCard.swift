// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// Settings › Training › the weekly training days (TASK-017 Part G2): seven day toggles. The store keeps the number
/// of days (a different count needs a new plan), so a day is moved by switching one off and another on; while the
/// count differs, one line says so and offers the existing "New plan" flow. Changes start next week.
struct TrainingDaysCard: View {
    /// The plan's weekdays as saved (ISO, Monday = 1).
    let saved: [Int]
    /// `TrainingStore.setTrainingDays`; throws `TrainingDaysRefusal.differentCount` for another number of days.
    let set: ([Int]) throws -> Void
    let newPlan: () -> Void
    /// Fixtures: start with the toggles mid-change (as if the user had switched these).
    var startDraft: [Int]? = nil
    @State private var draft: Set<Int>?
    @State private var refused = false
    @State private var failed = false
    @State private var applied: Set<Int>?
    @Environment(\.locale) private var locale

    private var current: Set<Int> { draft ?? Set(saved) }
    private var count: Int { (applied ?? Set(saved)).count }

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsCard {
            HStack(alignment: .firstTextBaseline) {
                SettingsType.name(Text(verbatim: copy.text("courtesy.days.title")))
                Spacer(minLength: 8)
                Text(verbatim: copy.text("courtesy.days.count", TrainingNumber.count(current.count), TrainingNumber.count(7)))
                    .font(BBFont.face(.anton, 18, relativeTo: .headline)).tracking(18 * 0.04).monospacedDigit()
                    .foregroundStyle(current.count == count ? BBColor.lime : BBColor.yellow)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 6) {
                ForEach(1...7, id: \.self) { day in chip(day, copy: copy) }
            }
            if refused && current.count != count {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsType.note(Text(verbatim: copy.text("courtesy.days.refused", TrainingNumber.count(count))))
                        .foregroundStyle(BBColor.yellow)
                    SettingsKey(title: copy.text("courtesy.days.newPlan"), id: "settings.days.newPlan", action: newPlan)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("settings.days.refused")
            } else if failed {
                SettingsType.note(Text(verbatim: copy.text("Couldn’t save changes")))
            }
            SettingsType.note(Text(verbatim: copy.text("courtesy.days.nextWeek")))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.days")
        .onAppear {
            guard draft == nil, let startDraft else { return }
            draft = Set(startDraft)
            refused = startDraft.count != saved.count
        }
    }

    private func chip(_ day: Int, copy: TrainingCopy) -> some View {
        let on = current.contains(day)
        return Button { toggle(day) } label: {
            Text(verbatim: Self.letter(day, locale: locale))
                .font(BBFont.face(.anton, 17, relativeTo: .headline)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? BBColor.ink : BBSettingsInk.quiet)
                .frame(maxWidth: .infinity, minHeight: 40)
                .bbBox(10, fill: on ? BBColor.lime : BBSettingsInk.switchWell, border: BBColor.ink, width: 2.5,
                       shadow: on ? CGSize(width: 2, height: 3) : .zero, shadowColor: .black)
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.choice)
        .accessibilityLabel(Text(verbatim: Self.name(day, locale: locale)))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("settings.day." + String(day))
    }

    private func toggle(_ day: Int) {
        var next = current
        if next.contains(day) { next.remove(day) } else { next.insert(day) }
        draft = next
        failed = false
        do {
            try set(next.sorted())
            applied = next
            refused = false
        } catch TrainingDaysRefusal.differentCount {
            refused = true
        } catch {
            refused = next.count != count
            failed = !refused
        }
    }

    /// Monday-first ISO weekday → the calendar's weekday index (Sunday = 1).
    private static func symbolIndex(_ iso: Int) -> Int { iso % 7 }
    /// The very short day name ("M", "X" in Spanish for Wednesday).
    static func letter(_ iso: Int, locale: Locale) -> String {
        var cal = Calendar(identifier: .gregorian); cal.locale = locale
        return cal.veryShortStandaloneWeekdaySymbols[symbolIndex(iso)].uppercased(with: locale)
    }
    static func name(_ iso: Int, locale: Locale) -> String {
        var cal = Calendar(identifier: .gregorian); cal.locale = locale
        return cal.standaloneWeekdaySymbols[symbolIndex(iso)]
    }
}
