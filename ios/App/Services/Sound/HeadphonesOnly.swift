// SPDX-License-Identifier: AGPL-3.0-only
import AVFAudio
import Foundation

/// Settings › Sound › "Headphones only" (TASK-023, docs/02 §5.51). Default off: the coach shouting from the phone's
/// speaker is part of the style (founder). On: whenever the output is the phone's own speaker or receiver, the coach's
/// clips and the sound effects do not play (the balloons still show, words only, as with a call); once headphones,
/// AirPods, a car, or a speaker over Bluetooth or AirPlay is the output, they play again by themselves. Decided at the
/// moment of playing from the current route (`AudioRouteProbe`); a sound already playing when the output falls back
/// to the phone's speaker stops (`stopsPlaying`). Notification sounds are the system's and are not affected.
struct HeadphonesOnly: Sendable {
    /// The stored switch (UserDefaults, default off).
    static let key = "sound.headphonesOnly"

    let switchOn: @Sendable () -> Bool
    let phoneSpeaker: @Sendable () -> Bool

    /// The switch from the app's defaults, the route from the audio session (read only while the switch is on).
    static let system = HeadphonesOnly(switchOn: { UserDefaults.standard.bool(forKey: key) },
                                       phoneSpeaker: { SystemAudioRoute().phoneSpeaker() })

    /// The rule itself: silent exactly when the switch is on and the sound would come out of the phone.
    static func silences(switchOn: Bool, phoneSpeaker: Bool) -> Bool { switchOn && phoneSpeaker }

    /// A route change stops what is playing when the output that was in use went away (headphones unplugged, AirPods
    /// out of the ears or out of range) and the sound would now come out of the phone. Any other reason (a new device,
    /// a category change) leaves a playing sound alone; the next sound is judged when it asks to play.
    static func stopsPlaying(reason: AVAudioSession.RouteChangeReason, switchOn: Bool, phoneSpeaker: Bool) -> Bool {
        reason == .oldDeviceUnavailable && silences(switchOn: switchOn, phoneSpeaker: phoneSpeaker)
    }

    /// Nothing may sound right now. The route is not read while the switch is off.
    var silencesNow: Bool { switchOn() && phoneSpeaker() }

    /// The decision for an `AVAudioSession.routeChangeNotification`.
    func stopsPlaying(after note: Notification) -> Bool {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw), reason == .oldDeviceUnavailable,
              switchOn() else { return false }
        return Self.stopsPlaying(reason: reason, switchOn: true, phoneSpeaker: phoneSpeaker())
    }
}
