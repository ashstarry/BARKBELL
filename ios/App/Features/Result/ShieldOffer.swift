// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import CoachDirector
import DesignSystem
import SwiftUI

/// The Rest Shield offer after an unwell exit (docs/06 §5.4 and §6; TASK-012 part C): the coach in the care pose,
/// one line, and three choices — "3 days", "A week", "Not now". Drawn like the low-sleep care moment
/// (`BBCoachInterrupt` care style, `BBCareKeys`), with no stress and no sound word.
///
/// A choice that the month's allowance clips says the real number on its key ("2 days"); a choice that would give
/// nothing is left out, and so is "A week" when it would give no more than "3 days". The host shows the view only
/// while `TrainingStore.shieldStatus.offerAfterUnwell` is true (nothing left this month: no offer).
struct ShieldOfferView: View {
    let coachID: String
    let three: ShieldGrant
    let week: ShieldGrant
    /// Called with the requested length (3 or 7); the store clips it to the allowance.
    let raise: (Int) -> Void
    let notNow: () -> Void
    @Environment(\.locale) private var locale

    private func copy(_ key: String, _ args: CVarArg...) -> String {
        args.isEmpty ? WorkoutCopy.text(key, locale) : String(format: WorkoutCopy.text(key, locale), locale: locale, arguments: args)
    }

    /// The key's words: the asked length, or the real number when the allowance clips it.
    static func label(_ grant: ShieldGrant, copy: (String, String?) -> String) -> String {
        if grant.granted == grant.requested { return copy(grant.requested == 7 ? "shield.offer.week" : "shield.offer.3", nil) }
        return grant.granted == 1 ? copy("shield.offer.1", nil) : copy("shield.offer.days", String(grant.granted))
    }
    private func label(_ grant: ShieldGrant) -> String {
        Self.label(grant) { key, value in value.map { copy(key, $0) } ?? copy(key) }
    }
    private var showThree: Bool { three.granted > 0 && three.refusal == nil }
    private var showWeek: Bool { week.granted > 0 && week.refusal == nil && week.granted > (showThree ? three.granted : 0) }

    var body: some View {
        ZStack {
            // The result page under it is busy (lime keys, big numbers): hush it more than the care veil alone does.
            BBColor.background.opacity(0.82).ignoresSafeArea().accessibilityHidden(true)
            moment
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shield.offer")
    }

    private var moment: some View {
        BBCoachInterrupt(
            style: .care, line: copy("modal.unwell.body"),
            placement: BBInterruptPlacement(edge: .bottomTrailing, angle: 0),
            portraitFace: TrainingArt.headBounds(coachID, "care"), onDismiss: notNow
        ) {
            TrainingArt.coach(coachID, "care").scaledToFit()
        } actions: {
            BBCareKeys(note: nil) {
                HStack(spacing: 10) {
                    if showThree { key(three, id: "shield.offer.3") }
                    if showWeek { key(week, id: "shield.offer.7") }
                }
            } secondary: {
                Button(action: notNow) { Text(verbatim: copy("shield.offer.no")) }
                    .buttonStyle(BBButtonStyle(ghost: .init(height: 48, fontSize: 17))).bbKeySound(.back)
                    .accessibilityIdentifier("shield.offer.no")
            }
        }
    }

    private func key(_ grant: ShieldGrant, id: String) -> some View {
        Button { raise(grant.requested) } label: { Text(verbatim: label(grant)).lineLimit(1) }
            // TASK-031: raising the shield is a signature moment (its clang): no click as well.
            .buttonStyle(BBActionButtonStyle(height: 56, fontSize: 22, arrow: nil)).bbKeySound(.none)
            .accessibilityLabel(Text(verbatim: copy("Rest Shield") + ": " + label(grant)))
            .accessibilityIdentifier(id)
    }
}
