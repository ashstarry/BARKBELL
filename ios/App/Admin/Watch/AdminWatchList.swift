// SPDX-License-Identifier: AGPL-3.0-only
#if BARKBELL_ADMIN
import SwiftUI
import WatchConnectivity
import WatchLink

/// TASK-019: the admin watch app's small list, opened by a long press on the idle page (the one entry point is in
/// `Watch/Screens/Live/LiveRoot.swift`). Three things: every `--screen` fixture, the clock offset the phone's admin
/// panel last sent, and the build. Only in the admin flavour; the watch team's screens are shown, never changed.
struct AdminWatchList: View {
    /// The fixture ids the watch screens answer (`Watch/Screens/Fixtures/*.swift`, plain `case "Wnn"` routes).
    static let screens = [
        "W01", "W01b", "W02", "W03", "W03b", "W04", "W04first", "W05", "W06", "W07", "W07b", "W07quiet", "W08", "W09",
        "W10", "W11", "W11b", "W12", "W13", "W13off", "W14", "W14gold", "W14void", "W14wait", "W15", "W16", "W16stats",
        "W16wait", "W17", "W17offline", "W17unwell", "W17void", "W17wait", "W18", "W18far", "W18near", "W18nope",
        "W18store", "W19", "W20", "W21", "W21b", "W22", "W23", "W24", "W25", "W26", "W26heart", "W27", "W28", "W29",
        "W29pause", "W29prep", "W30", "W30done", "W31", "W31inline", "W32", "W32aod", "W33", "W34", "W35", "W36",
    ]
    /// The key the phone's admin panel merges into its application context (`AdminWatchMirror` on the phone).
    static let offsetKey = "admin.clockOffset"
    @State private var spanish = false
    @State private var coach = Coach.mack

    private var offsetText: String {
        guard WCSession.isSupported() else { return "no link" }
        guard let seconds = WCSession.default.receivedApplicationContext[Self.offsetKey] as? Double else {
            return "real time (nothing sent)"
        }
        if seconds == 0 { return "real time" }
        let hours = seconds / 3600
        return hours.magnitude >= 24 ? String(format: "%+.1f days", hours / 24) : String(format: "%+.1f h", hours)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Phone clock") { Text(verbatim: offsetText).font(.footnote) }
                Section("Build") {
                    Text(verbatim: "\(BuildIdentity.flavor.rawValue) \(BuildIdentity.version) (\(BuildIdentity.build))")
                    Text(verbatim: Bundle.main.bundleIdentifier ?? "?").font(.footnote)
                    Text(verbatim: "commit " + BuildIdentity.gitCommit).font(.footnote)
                }
                Section("Screens") {
                    Toggle("Spanish", isOn: $spanish)
                    Picker("Coach", selection: $coach) {
                        ForEach(Coach.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag($0) }
                    }
                    ForEach(Self.screens, id: \.self) { id in
                        NavigationLink(id) {
                            Fixtures.view(id, Sample(coach: coach, language: spanish ? .spanish : .english))
                                .navigationBarBackButtonHidden(false)
                        }
                    }
                }
            }
            .navigationTitle("Admin")
        }
    }
}

extension View {
    /// The admin list behind a long press (admin flavour only).
    func adminWatchEntry() -> some View { modifier(AdminWatchEntry()) }
}

private struct AdminWatchEntry: ViewModifier {
    @State private var open = false
    func body(content: Content) -> some View {
        content
            .onLongPressGesture(minimumDuration: 1.2) { open = true }
            .sheet(isPresented: $open) { AdminWatchList() }
    }
}
#endif
