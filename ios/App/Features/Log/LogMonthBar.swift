// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// `BBMonthBar` (`.month`, DesignSystem/Log.swift) value for value, with two changes for TASK-028 B1 ("NOVEMBER 2026"):
/// the month may shrink to half size before it truncates, and `compact` shows the count without the tally marks.
/// The page uses `compact` where the title shares the bar's row (the tight densities), so "SEPTIEMBRE 2026" still fits.
// DECISION: kept beside the screen rather than in DesignSystem (another builder's package this round); the lead may
// fold `compact` and the smaller scale factor into `BBMonthBar` and delete this copy.
struct LogMonthBar<Previous: View, Next: View>: View {
    let month: Text
    let count: Int
    let countText: Text
    var compact = false
    @ViewBuilder let previous: Previous
    @ViewBuilder let next: Next
    @ScaledMetric(relativeTo: .title3) private var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: 8) {
            previous
            month.font(BBFont.face(.anton, 21, relativeTo: .title3)).tracking(21 * 0.04).lineLimit(1).minimumScaleFactor(0.5)
                .layoutPriority(1)
            next
            Spacer(minLength: 0)
            BBTallyPlate(count: compact ? 0 : count, label: countText)
        }
        .foregroundStyle(BBColor.ink)
        .padding(.horizontal, 10 + 3)
        .frame(height: 44 * min(scale, 1.3))
        .bbBox(12, fill: BBColor.yellow, border: BBColor.ink, width: 3, shadow: CGSize(width: 0, height: 4), shadowColor: .black)
        .rotationEffect(.degrees(-0.6))
    }
}
