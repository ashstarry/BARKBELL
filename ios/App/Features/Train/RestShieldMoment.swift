// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import DesignSystem
import SwiftUI

/// The Rest Shield (`docs/02` §5.37, pact clause 4): the home's shield key opens this care moment — the coach in the
/// care pose, one line, and the choices. Drawn like the low-sleep moment (`BBCoachInterrupt` in the care style, the
/// sticker under the header, `BBCareKeys` at the bottom), because both are the coach standing down.
///
/// - Shield down: "3 days" and "A week" (the real number when the month's allowance clips a choice; a choice that
///   would add nothing is hidden), and the days left this month in small type.
/// - Shield up: the last day, and one key "Lower the shield".
/// - Allowance spent: the line says so; no keys.
struct RestShieldMoment: View {
    struct Model: Equatable {
        var up: Bool
        var lastDay: Date?
        var daysLeft: Int
        var raise3: ShieldGrant
        var raise7: ShieldGrant

        init(up: Bool, lastDay: Date?, daysLeft: Int, raise3: ShieldGrant, raise7: ShieldGrant) {
            self.up = up; self.lastDay = lastDay; self.daysLeft = daysLeft; self.raise3 = raise3; self.raise7 = raise7
        }
        init(_ status: ShieldStatus) {
            self.init(up: status.isUp, lastDay: status.lastDay, daysLeft: status.daysLeftThisMonth,
                      raise3: status.raise3, raise7: status.raise7)
        }

        /// The keys to offer while the shield is down: the 3-day request first, then the week.
        // DECISION: a week that the allowance clips to the same number of days as "3 days" is hidden — two keys that
        // do the same thing read as a trick question.
        var choices: [ShieldGrant] {
            guard !up else { return [] }
            var result: [ShieldGrant] = []
            if raise3.refusal == nil, raise3.granted > 0 { result.append(raise3) }
            if raise7.refusal == nil, raise7.granted > 0, raise7.granted > (result.first?.granted ?? 0) { result.append(raise7) }
            return result
        }
    }
    struct Actions {
        var raise: (Int) -> Void = { _ in }
        var lower: () -> Void = {}
        var close: () -> Void = {}
    }
    let model: Model
    let coachID: String
    let actions: Actions
    @Environment(\.locale) private var locale

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }

    private func lastDay(_ date: Date) -> String {
        date.formatted(.dateTime.locale(locale).weekday(.wide).month(.abbreviated).day())
    }

    private var line: String {
        if model.up { return copy.text("shield.line.up") }
        return model.choices.isEmpty ? copy.text("shield.line.spent") : copy.text("shield.line.down")
    }

    private var left: String {
        copy.text("shield.left", TrainingNumber.count(model.daysLeft), TrainingNumber.count(ShieldRules.monthlyLimit))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            BBCoachInterrupt(
                style: .care, line: line,
                hint: model.up || !model.choices.isEmpty ? nil : Text(verbatim: copy.text("Tap anywhere")),
                placement: BBInterruptPlacement(edge: .bottomTrailing, angle: 0),
                portraitFace: TrainingArt.headBounds(coachID, "care"), onDismiss: actions.close
            ) {
                TrainingArt.coach(coachID, "care").scaledToFit()
            } actions: {
                keys
            }
            .accessibilityIdentifier(model.up ? "shield.moment.up" : "shield.moment.down")
            sticker
                .padding(.leading, 18).padding(.top, 140)
                .allowsHitTesting(false)
        }
    }

    private var sticker: some View {
        let title = copy.text(model.up ? "shield.sticker.up" : "Rest Shield")
        let detail = model.up ? copy.text("shield.sticker.through", model.lastDay.map(lastDay) ?? "")
            : model.choices.isEmpty ? left : copy.text("shield.sticker.down")
        return BBBodySticker(title: Text(verbatim: title.uppercased(with: locale)), detail: Text(verbatim: detail), angle: -3)
            .fixedSize()
            .accessibilityIdentifier("shield.sticker")
    }

    private func label(_ grant: ShieldGrant) -> String {
        if grant.requested == 7, grant.granted == 7 { return copy.text("shield.raise.week") }
        if grant.granted == 1 { return copy.text("shield.raise.one") }
        return copy.text("shield.raise.days", TrainingNumber.count(grant.granted))
    }

    @ViewBuilder private var keys: some View {
        if model.up {
            BBCareKeys(note: nil) {
                Button(action: actions.lower) { Text(verbatim: copy.text("shield.lower")) }
                    .buttonStyle(BBActionButtonStyle(arrow: nil))
                    .accessibilityIdentifier("shield.lower")
            } secondary: { EmptyView() }
        } else if let first = model.choices.first {
            BBCareKeys(note: Text(verbatim: left)) {
                // TASK-031: raising the shield is a signature moment (`.shieldOn`, its clang): no click as well.
                Button { actions.raise(first.requested) } label: { Text(verbatim: label(first)) }
                    .buttonStyle(BBActionButtonStyle(arrow: nil)).bbKeySound(.none)
                    .accessibilityIdentifier("shield.raise." + String(first.requested))
            } secondary: {
                if model.choices.count > 1 {
                    let week = model.choices[1]
                    Button { actions.raise(week.requested) } label: { Text(verbatim: label(week)) }
                        .buttonStyle(BBButtonStyle(ghost: .init(height: 48, fontSize: 17))).bbKeySound(.none)
                        .accessibilityIdentifier("shield.raise." + String(week.requested))
                }
            }
        }
    }
}
