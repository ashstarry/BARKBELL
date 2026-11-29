// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// MARK: - Key sounds (TASK-031)

/// What a key says when it is pressed (TASK-031, founder 2026-11-28): every key makes exactly one sound, by level.
/// The shared key styles decide it in one place: each has a default (`keySound`), `.bbKeySound(_:)` overrides it for a
/// key or a whole subtree, and the press is reported through `EnvironmentValues.bbKeyPress`, which the app root
/// points at its sound engine (this package cannot see the engine).
public enum BBKeySound: String, CaseIterable, Sendable {
    /// Level 1: the one main action of a screen or sheet (the large lime or yellow key).
    case big
    /// Level 2: picking one of several, switching something on or off in place.
    case choice
    /// Level 3: going back one step, closing or dismissing a page, sheet or card.
    case back
    /// Level 4: every other key, no haptic.
    case small
    /// Level 4 with a light haptic: the keys used mid-set with one thumb (pause and resume, the steppers).
    case smallFelt
    /// Level 0 (the key's press is a signature moment with its own sound, cued by the screen) or not a key.
    case none
}

/// Where the shared key styles report a press. The default reports nothing (previews, the package's own tests);
/// the app root sets one that cues its sound engine.
public struct BBKeyPress: Sendable {
    let handler: @MainActor @Sendable (BBKeySound) -> Void

    public init(_ handler: @escaping @MainActor @Sendable (BBKeySound) -> Void) { self.handler = handler }

    /// Reports a press of a key of `sound`'s level; `.none` reports nothing.
    @MainActor public func callAsFunction(_ sound: BBKeySound) {
        guard sound != .none else { return }
        handler(sound)
    }

    /// Reports nothing.
    public static let silent = BBKeyPress { _ in }
}

private struct BBKeyPressKey: EnvironmentKey {
    static let defaultValue = BBKeyPress.silent
}

private struct BBKeySoundOverrideKey: EnvironmentKey {
    static let defaultValue: BBKeySound? = nil
}

public extension EnvironmentValues {
    /// Where the shared key styles report a press (set once at the app root, and by the silent fixtures).
    var bbKeyPress: BBKeyPress {
        get { self[BBKeyPressKey.self] }
        set { self[BBKeyPressKey.self] = newValue }
    }

    /// The level set by the nearest `.bbKeySound(_:)`, or nil (each style's own default).
    var bbKeySoundOverride: BBKeySound? {
        get { self[BBKeySoundOverrideKey.self] }
        set { self[BBKeySoundOverrideKey.self] = newValue }
    }
}

public extension View {
    /// Overrides the key sound of every shared key style in this view (a key, or a whole subtree; the nearest wins).
    /// Put it on the `Button` (or around it), not inside its label: the style reads it outside the label.
    /// `.none` marks a key whose press is a signature moment (its screen cues that moment) or that is not a key.
    func bbKeySound(_ sound: BBKeySound) -> some View { environment(\.bbKeySoundOverride, sound) }

    /// The click of a shared key style: reports `fallback` (or the nearest override) the moment the key goes down and
    /// is recognised as a press (`isPressed` turns true), like a physical key. A touch that becomes a scroll before it
    /// is recognised never turns `isPressed` on, so it never clicks; a disabled key never does either.
    func bbKeyClick(pressed: Bool, _ fallback: BBKeySound) -> some View {
        modifier(BBKeyClick(pressed: pressed, fallback: fallback))
    }
}

/// The level a key reports: the nearest override, else the style's own.
public func bbResolvedKeySound(override: BBKeySound?, fallback: BBKeySound) -> BBKeySound { override ?? fallback }

private struct BBKeyClick: ViewModifier {
    let pressed: Bool
    let fallback: BBKeySound
    @Environment(\.bbKeyPress) private var press
    @Environment(\.bbKeySoundOverride) private var override
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content.onChange(of: pressed) { was, now in
            guard now, !was, enabled else { return }
            press(bbResolvedKeySound(override: override, fallback: fallback))
        }
    }
}
