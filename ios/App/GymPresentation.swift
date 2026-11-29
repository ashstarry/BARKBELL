// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import DesignSystem
import SwiftUI

/// The coach's art name for a profile (the four coaches; Mack otherwise).
func artName(for profile: UserProfile) -> String {
    let name = profile.coachID.capitalized
    return ["Mack", "Roxie", "Rocco", "Vera"].contains(name) ? name : "Mack"
}

struct SheetPage<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    var title: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SectionTitle(title, size: 27)
                Spacer()
                // TASK-031: a shared key style so the ✕ clicks (back); lime as the default style drew it.
                Button { dismiss() } label: {
                    Image(systemName: "xmark").foregroundStyle(BBColor.lime).frame(width: 44, height: 44)
                }.buttonStyle(BBPressStyle()).bbKeySound(.back).accessibilityLabel("Close")
            }.padding(.horizontal, 16).padding(.top, 10)
            Page { content }
        }
        .background(BBColor.background.ignoresSafeArea())
        .foregroundStyle(BBColor.text)
        .presentationDragIndicator(.visible)
    }
}
