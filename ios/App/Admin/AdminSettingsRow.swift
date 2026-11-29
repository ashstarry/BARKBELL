// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import DesignSystem
import SwiftUI

/// TASK-019: "ADMIN PANEL" at the top of Settings (admin build only; the gear tab opens the same panel).
struct AdminSettingsRow: View {
    var body: some View {
        Button { AdminCenter.shared.open = true } label: {
            HStack {
                Image(systemName: "gearshape.fill")
                Text(verbatim: "ADMIN PANEL").font(.system(size: 15, weight: .heavy))
                Spacer()
                Text(verbatim: "CLOCK " + AdminActions.describe(AppClock.offset)).font(.caption.monospaced())
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(BBColor.lime)
        }
        .accessibilityIdentifier("settings.admin")
    }
}
#endif
