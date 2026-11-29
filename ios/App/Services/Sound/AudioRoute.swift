// SPDX-License-Identifier: AGPL-3.0-only
import AVFoundation

/// The current audio output, read at the moment of asking (a fake in tests). One seam for two questions: card #058
/// Bass Boosted ("is a headphone or Bluetooth output connected") and TASK-023's Settings › Sound › "Headphones only"
/// ("would a sound come out of the phone's own speaker"). Moved here from `Services/Training` (TASK-023) because the
/// coach's voice and the sound effects ask it too; `TrainingStore.audioRoute` is unchanged.
protocol AudioRouteProbe {
    func headphonesConnected() -> Bool
    /// True when the output is the phone's built-in speaker or receiver (nothing else is connected).
    func phoneSpeaker() -> Bool
}

extension AudioRouteProbe {
    /// A probe that only answers the headphones question: anything that is not headphones counts as the phone.
    func phoneSpeaker() -> Bool { !headphonesConnected() }
}

/// The device's current route (`AVAudioSession.currentRoute`).
struct SystemAudioRoute: AudioRouteProbe, Sendable {
    /// Card #058's headphones: wired or USB-C headphones, AirPods and other Bluetooth outputs (A2DP, HFP, LE).
    static let ports: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
    /// The phone's own outputs: the loudspeaker and the earpiece. Everything else (headphones, Bluetooth, AirPlay,
    /// CarPlay and car audio, USB audio, HDMI, line out) is somewhere the user chose to send sound.
    static let phonePorts: Set<AVAudioSession.Port> = [.builtInSpeaker, .builtInReceiver]

    /// True when every output is the phone's own speaker or receiver.
    // DECISION: a route with no output at all (a moment in the middle of a route change) counts as the phone's
    // speaker: with "Headphones only" on, an unknown output stays silent rather than risk the loudspeaker.
    static func isPhoneSpeaker(_ outputs: [AVAudioSession.Port]) -> Bool { outputs.allSatisfy(phonePorts.contains) }

    func headphonesConnected() -> Bool { outputs().contains { Self.ports.contains($0) } }
    func phoneSpeaker() -> Bool { Self.isPhoneSpeaker(outputs()) }

    private func outputs() -> [AVAudioSession.Port] {
        AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
    }
}
