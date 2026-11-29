// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import DesignSystem
import SwiftUI
import UIKit

/// TASK-019: the admin entry on every screen. Two small windows above the app's own (so they stay on top of full-screen
/// covers, sheets and fixtures): the gear tab on the screen edge (drag to move, tap to open; while the panel is open
/// the same window grows to the whole screen and holds the panel) and the clock banner while the clock is moved.
/// Windows the size of what they show never take a touch from the app.
@MainActor final class AdminOverlay {
    static let shared = AdminOverlay()
    private var gear: UIWindow?
    private var banner: UIWindow?
    private static let tabSize = CGSize(width: 34, height: 58)
    private static let positionKey = "admin.gear.position"

    /// The gear's place: which edge and how far down (0…1).
    private var position: (right: Bool, y: CGFloat) {
        get {
            let stored = UserDefaults.standard.array(forKey: Self.positionKey) as? [Double]
            return stored.map { ($0[0] > 0, CGFloat($0[1])) } ?? (true, 0.62)
        }
        set { UserDefaults.standard.set([newValue.right ? 1 : 0, Double(newValue.y)], forKey: Self.positionKey) }
    }

    func install() {
        guard gear == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState != .unattached }) ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
        else { return }
        let gear = UIWindow(windowScene: scene)
        gear.windowLevel = .alert + 1
        gear.backgroundColor = .clear
        let host = UIHostingController(rootView: AdminGearRoot(drag: { [weak self] in self?.drag($0) },
                                                               dropped: { [weak self] in self?.drop() }))
        host.view.backgroundColor = .clear
        gear.rootViewController = host
        gear.isHidden = false
        self.gear = gear

        let banner = UIWindow(windowScene: scene)
        banner.windowLevel = .alert + 2
        banner.backgroundColor = .clear
        banner.isUserInteractionEnabled = false
        let bannerHost = UIHostingController(rootView: AdminClockBanner())
        bannerHost.view.backgroundColor = .clear
        banner.rootViewController = bannerHost
        self.banner = banner
        layout()
    }

    /// Size the windows for the current state.
    func layout() {
        guard let gear, let screen = gear.windowScene?.screen.bounds else { return }
        if AdminCenter.shared.open {
            gear.frame = screen
        } else {
            let p = position
            let size = Self.tabSize
            let top = gear.windowScene?.windows.first?.safeAreaInsets.top ?? 44
            let y = min(max(top, screen.height * p.y - size.height / 2), screen.height - size.height - 40)
            gear.frame = CGRect(x: p.right ? screen.width - size.width : 0, y: y, width: size.width, height: size.height)
        }
        if let banner {
            let top = gear.windowScene?.windows.first?.safeAreaInsets.top ?? 44
            banner.frame = CGRect(x: screen.width / 2 - 110, y: max(0, top - 18), width: 220, height: 22)
            banner.isHidden = AppClock.offset == 0
        }
    }

    private var dragStart: CGRect?
    private func drag(_ translation: CGSize) {
        guard let gear, !AdminCenter.shared.open else { return }
        let start = dragStart ?? gear.frame
        dragStart = start
        gear.frame.origin = CGPoint(x: start.minX + translation.width, y: start.minY + translation.height)
    }
    private func drop() {
        guard let gear, let screen = gear.windowScene?.screen.bounds else { return }
        dragStart = nil
        position = (gear.frame.midX > screen.width / 2, gear.frame.midY / screen.height)
        UIView.animate(withDuration: 0.18) { self.layout() }
    }
}

/// The gear tab, or the whole panel while it is open.
private struct AdminGearRoot: View {
    let drag: (CGSize) -> Void
    let dropped: () -> Void
    @State private var center = AdminCenter.shared

    var body: some View {
        if center.open {
            AdminPanel().preferredColorScheme(.dark)
        } else {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 17, weight: .black))
                .foregroundStyle(BBColor.background)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(BBColor.lime, in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.black, lineWidth: 2) }
                .contentShape(Rectangle())
                .onTapGesture { center.open = true }
                .gesture(DragGesture(minimumDistance: 6).onChanged { drag($0.translation) }.onEnded { _ in dropped() })
                .accessibilityLabel("Admin panel")
                .accessibilityIdentifier("admin.gear")
                .accessibilityAddTraits(.isButton)
        }
    }
}

/// "CLOCK +2 d" over the status bar while the app's clock is moved.
private struct AdminClockBanner: View {
    @State private var center = AdminCenter.shared
    var body: some View {
        let _ = center.offset
        Text(verbatim: "CLOCK " + AdminActions.describe(AppClock.offset))
            .font(.system(size: 11, weight: .heavy, design: .monospaced))
            .foregroundStyle(.black)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color(red: 1, green: 0.42, blue: 0.2), in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("admin.clockBanner")
            .onChange(of: center.offset) { _, _ in AdminOverlay.shared.layout() }
    }
}
#endif
