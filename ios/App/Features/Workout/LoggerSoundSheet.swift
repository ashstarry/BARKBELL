// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import SwiftData
import SwiftUI

/// TASK-036: the talk tip's key. Settings › Sound ("Coach talk" and the rest of the page) as a sheet over the workout,
/// bound exactly as `SettingsScreen` binds it, so the workout never leaves the screen.
struct LoggerSoundSheet: View {
  @Environment(\.modelContext) private var context
  @Environment(CoachSession.self) private var coachSession
  @Query private var profiles: [UserProfile]
  @AppStorage(CoachTalk.key) private var talk = CoachTalk.current.rawValue
  @AppStorage(CoachAudio.lowerOthersKey) private var lowerOthers = true
  @AppStorage(SoundEffects.enabledKey) private var effectsOn = true
  @AppStorage(HeadphonesOnly.key) private var headphonesOnly = false
  @AppStorage(MusicRule.settingKey) private var musicOn = true

  var body: some View {
    if let profile = profiles.first {
      SoundPanel(
        voiceOn: Binding(get: { profile.voiceEnabled }, set: { enabled in
          profile.voiceEnabled = enabled
          save()
          coachSession.configure(profile)
        }),
        volume: Binding(get: { coachSession.volume }, set: { coachSession.setVolume($0, profile: profile) }),
        talk: Binding(get: { CoachSettings.Talk(rawValue: talk) ?? .normal }, set: {
          talk = $0.rawValue
          coachSession.configure(profile)
        }),
        lowerOthers: $lowerOthers,
        effects: $effectsOn,
        headphonesOnly: $headphonesOnly,
        music: $musicOn,
        voices: VoiceRow.rows(coachSession.voices, currentCoach: profile.coachID, language: profile.languageCode),
        removeVoice: { coach in coachSession.voices.remove(VoicePackID(coach: coach, language: profile.languageCode)) })
    }
  }

  private func save() {
    do { try context.save() } catch { context.rollback() }
  }
}
