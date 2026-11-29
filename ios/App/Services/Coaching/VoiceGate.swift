// SPDX-License-Identifier: AGPL-3.0-only
import AVFAudio
import CallKit
import Foundation
import UIKit

/// Whether a coach clip may start right now (a fake in tests). A phone call always wins (founder, 2026-11-26).
protocol VoiceGate: AnyObject, Sendable {
    /// True while a call rings or is connected, or another audio interruption (Siri, an alarm, FaceTime) has not
    /// ended. While blocked the director gets "no clip" for every line: words only, no voice budget spent, and
    /// nothing is queued to play later.
    var blocked: Bool { get }
}

/// Calls from CallKit's observer (any call not ended) plus the audio session's interruptions.
final class SystemVoiceGate: NSObject, VoiceGate, CXCallObserverDelegate, @unchecked Sendable {
    static let shared = SystemVoiceGate()

    private let lock = NSLock()
    private var callActive = false
    private var interrupted = false
    private let observer = CXCallObserver()
    private var tokens: [NSObjectProtocol] = []

    override init() {
        super.init()
        observer.setDelegate(self, queue: .main)
        callActive = observer.calls.contains { !$0.hasEnded }
        let centre = NotificationCenter.default
        tokens.append(centre.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            self?.set(interrupted: type == .began)
        })
        // The system does not promise an "ended" for every interruption: coming back to the foreground with no
        // call in progress counts as the end.
        tokens.append(centre.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let calls = self.observer.calls.contains { !$0.hasEnded }
            self.lock.withLock { self.callActive = calls; if !calls { self.interrupted = false } }
        })
    }

    var blocked: Bool { lock.withLock { callActive || interrupted } }

    private func set(interrupted value: Bool) { lock.withLock { interrupted = value } }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        let active = callObserver.calls.contains { !$0.hasEnded }
        lock.withLock { callActive = active }
    }
}
