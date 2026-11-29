// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// The small speaker key on a spoken coach moment (full-screen moment, balloon, cardio whisper): one tap and the
/// coach's voice is off for the rest of this workout — the words keep showing, the next workout speaks again, the
/// permanent switch stays in Settings › Sound. After the tap, one short line confirms it for a moment.
/// Placed by the views that show a coach line with one `.overlay { CoachVoiceKey() }` each.
struct CoachVoiceKey: View {
    @Environment(CoachSession.self) private var coach
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        Group {
            if coach.voiceMuteNotice {
                Text(verbatim: copy.text("coach.voice.muted"))
                    .font(BBFont.face(.barlow(800), 14, relativeTo: .footnote)).tracking(14 * 0.04)
                    .foregroundStyle(BBColor.ink)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .bbBox(10, fill: BBColor.lime, border: BBColor.ink, width: 2)
                    .accessibilityIdentifier("coach.voice.muted")
                    .accessibilityAddTraits(.updatesFrequently)
                    .transition(.opacity)
            } else if coach.canMuteVoice {
                Button { withAnimation(.snappy) { coach.muteVoiceForThisWorkout() } } label: {
                    Image(systemName: "speaker.slash.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(BBColor.text)
                        .frame(width: 40, height: 40)
                        .bbBox(11, fill: BBColor.ink.opacity(0.82), border: BBColor.line, width: 2)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BBPressStyle())
                .accessibilityLabel(Text(verbatim: copy.text("coach.voice.mute")))
                .accessibilityIdentifier("coach.voice.mute")
            }
        }
        .padding(8)
    }
}

/// The speaker key in the logger's top bar, left of pause (mock-up `b14_voice_key`, founder decision 2026-11-28): always
/// there, for this workout only. The permanent switches stay in Settings › Sound; the home screen has no key.
/// - The workout music not in play (off in Settings, the user's own audio, the phone's speaker): the coach's voice on
///   or off, both ways, the same switch as `CoachVoiceKey` (a tap on either shows on this one), with the lime notice
///   under the top bar.
/// - The music in play (2026-11-29): three states, everything on → music off → everything off → everything on, each
///   press answered by the coach in the logger's balloon (`CoachSession.keyLine`). The picture tells them apart: waves
///   with a small note, waves alone, a slash (and a slash with the note when a coach moment's own key muted the voice
///   while the music plays on).
struct LoggerVoiceKey: View {
    @Environment(CoachSession.self) private var coach: CoachSession?
    @Environment(\.loggerSoundKeyFixture) private var fixtureKey
    @Environment(\.locale) private var locale

    var body: some View {
        // The logger's gallery fixtures run without a coach session: the key is drawn, inert; `-logger-voice-off`
        // draws it off with its notice, and the sound states draw the key they name (`loggerSoundKeyFixture`).
        let fixtureOff = coach == nil && ProcessInfo.processInfo.arguments.contains("-logger-voice-off")
        let copy = TrainingCopy(locale: locale)
        let key = coach?.soundKey ?? fixtureKey ?? (fixtureOff ? .voiceOff : .voiceOn)
        Group {
            Button { withAnimation(.snappy) { coach?.pressSoundKey() } } label: {
                LoggerSoundKeyFace(key: key)
                    .frame(width: 34, height: 34)
                    .bbBox(11, fill: BBColor.card, border: BBColor.line, width: 2)
                    .bbHitArea(width: 34, height: 34)
            }
            .buttonStyle(BBPressStyle()).bbKeySound(.small)
            .accessibilityLabel(Text(verbatim: copy.text(Self.labelKey(key))))
            .accessibilityValue(Text(verbatim: key.threeState ? copy.text("logger.sound.state." + Self.name(key)) : ""))
            .accessibilityIdentifier("logger.voice." + Self.name(key))
            .zIndex(2)
        }
    }

    /// The key's identifier suffix (`logger.voice.on` / `.off` as before; the three states by name).
    static func name(_ key: SoundKey) -> String {
        switch key {
        case .voiceOn: "on"
        case .voiceOff: "off"
        case .everything: "everything"
        case .musicOff: "musicOff"
        case .silent: "silent"
        case .musicOnly: "musicOnly"
        }
    }

    /// What a press does, said as the label (as the two-state key always did).
    static func labelKey(_ key: SoundKey) -> String {
        switch key {
        case .voiceOn: "coach.voice.mute"
        case .voiceOff: "coach.voice.unmute"
        case .everything: "logger.sound.next.musicOff"
        case .musicOff: "logger.sound.next.allOff"
        case .silent, .musicOnly: "logger.sound.next.allOn"
        }
    }
}

/// The key's picture: the speaker with waves (the coach talks) or with a slash (words only), and a small note at its
/// top right while the music plays. Same size, place and colours as the two-state key.
struct LoggerSoundKeyFace: View {
    let key: SoundKey

    var body: some View {
        let on = key.voice || key.music
        Image(systemName: key.voice ? "speaker.wave.2.fill" : "speaker.slash.fill")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(on ? BBColor.steel : Color(bbRGB: 0x6F7080))
            // The note sits in the box's top-right corner, clear of the waves.
            .offset(x: key.music ? -2 : 0, y: key.music ? 2 : 0)
            .frame(width: 34, height: 34)
            .overlay(alignment: .topTrailing) {
                if key.music {
                    Image(systemName: "music.note")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(BBColor.lime)
                        .padding(.top, 5).padding(.trailing, 5)
                }
            }
            .accessibilityHidden(true)
    }
}

private struct LoggerSoundKeyFixtureKey: EnvironmentKey {
    static let defaultValue: SoundKey? = nil
}

extension EnvironmentValues {
    /// The speaker key a logger fixture draws without a coach session (nil: the two-state key, on).
    var loggerSoundKeyFixture: SoundKey? {
        get { self[LoggerSoundKeyFixtureKey.self] }
        set { self[LoggerSoundKeyFixtureKey.self] = newValue }
    }
}
