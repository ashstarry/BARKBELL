// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import Foundation
import UIKit

/// The app's short sound effects (TASK-021, docs/02 §5.50). One file each, `App/Resources/Sounds/<rawValue>.caf`
/// (git-ignored: the real files and the synthesized stand-ins replace each other by name). A missing file is silence.
enum SoundEffect: String, CaseIterable, Sendable {
    case doorKick = "door_kick"
    case logoSting = "logo_sting"
    case stamp
    case setLog = "set_log"
    case restBell = "rest_bell"
    case prHit = "pr_hit"
    case scoreTick = "score_tick"
    case packRip = "pack_rip"
    case cardFlip = "card_flip"
    case revealCommon = "reveal_common"
    case revealRare = "reveal_rare"
    case revealLegend = "reveal_legend"
    case starUp = "star_up"
    case fanfare
    case shieldOn = "shield_on"
    // The feel pass (docs/02 §5.52): the app was "闷" on the device. Small, dry sounds for the hand, bigger ones for
    // the key moments.
    case uiTap = "ui_tap"
    case uiNext = "ui_next"
    case uiBack = "ui_back"
    /// TASK-031: the small key's click (pause, steppers, swap, links, tabs, the "+" keys...).
    case uiSmall = "ui_small"
    case planBuilt = "plan_built"
    case workoutStart = "workout_start"
    case workoutFinish = "workout_finish"
    case packDrop = "pack_drop"
    case whoosh

    /// The file name in the bundle's `Sounds` folder.
    var fileName: String { rawValue + ".caf" }

    /// The length the sound is designed to (TASK-021 table). Used until the real file's own length is known.
    var nominalLength: TimeInterval {
        switch self {
        case .doorKick: 0.8
        case .logoSting: 2.0
        case .stamp: 0.5
        case .setLog: 0.2
        case .restBell: 1.2
        case .prHit: 0.8
        case .scoreTick: 0.03
        case .packRip: 0.7
        case .cardFlip: 0.25
        case .revealCommon: 0.5
        case .revealRare: 0.8
        case .revealLegend: 1.5
        case .starUp: 1.2
        case .fanfare: 1.2
        case .shieldOn: 0.6
        case .uiTap: 0.06
        case .uiNext: 0.25
        case .uiBack: 0.15
        case .uiSmall: 0.05
        case .planBuilt: 1.4
        case .workoutStart: 1.2
        case .workoutFinish: 1.4
        case .packDrop: 0.5
        case .whoosh: 0.35
        }
    }

    /// How many copies of this sound may sound at once (later requests are dropped, never stacked into noise).
    var maxCopies: Int {
        switch self {
        case .setLog, .cardFlip, .uiTap, .uiSmall: 2
        default: 1
        }
    }

    /// The shortest time between two starts of this sound. The count-up's tick: at most ~22 per second.
    var minimumGap: TimeInterval {
        switch self {
        case .scoreTick: 0.045
        case .setLog: 0.08
        case .uiTap: 0.05
        // TASK-031: a fast double tap on a stepper clicks twice, a frantic drum roll does not machine-gun.
        case .uiSmall: 0.07
        default: 0
        }
    }

    /// Player volume (0…1). The generated files carry their own level, set per sound when they are exported
    /// (`prototypes-and-scripts/sfx_v1/process.py`: set_log and card_flip are quiet in the file itself, as the founder
    /// heard and approved them), so only the synthesized tick is turned down here.
    var gain: Float {
        switch self {
        case .scoreTick: 0.4
        default: 1
        }
    }

    /// What a coach clip asked for while this sound plays (or is about to) does. True: the clip waits for the sound to
    /// end (at most `SoundEffects.maxLeadIn`), so "the effect plays first and the clip follows". False: the sound
    /// gives way and is cut when the clip starts. A sound asked for while a clip plays (or waits) never starts.
    // DECISION: every sound leads except the count-up's tick, which is a texture, not a moment.
    // The hand sounds and the wipe are textures too: they never hold the coach back.
    var leadsCoach: Bool { ![.scoreTick, .uiTap, .uiBack, .uiSmall, .whoosh].contains(self) }

    /// VOICE-003 (founder, 2026-11-30): instant tap feedback plays even while the coach speaks (a short overlap is
    /// fine): the set's clink and the keys' clicks. Every other sound still never starts over the coach (the rest bell
    /// and the reveals among them; the coach, for its part, never talks into the rest's countdown and bell).
    var overCoach: Bool { [.setLog, .uiTap, .uiNext, .uiBack, .uiSmall].contains(self) }
}

/// The haptic that goes with a moment. It fires whether or not the sound does (switch off, call, coach speaking,
/// missing file, silent build).
enum MomentHaptic: Equatable, Sendable {
    /// The moment's view already plays one (`sensoryFeedback`); the engine adds nothing.
    case existing
    /// Deliberately none.
    case none
    case light, medium, heavy, rigid
    case success

    /// Plays it (UIKit's generators; a simulator ignores them).
    @MainActor func fire() {
        switch self {
        case .existing, .none: return
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .heavy: UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        case .rigid: UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }
}

/// A moment in the app that has a sound. The call sites name moments, never files: this table is the one place that
/// says which file and which haptic go with each (tested in `SoundEffectsTests`).
/// Not on scrolling, the watch, widgets or notifications. Every key has one sound (TASK-031): its moment's own, or
/// one of the four key clicks (`choiceTapped`, `stepForward`, `stepBack`, `smallKey`), which the shared key styles
/// report by level (`BBKeySound`, `SoundEffects.key`).
enum SoundMoment: String, CaseIterable, Sendable {
    /// First-launch splash: the key or the picture is tapped.
    case doorKicked
    /// Right after the door kick, the first time only on this install.
    case brandSting
    /// The pact's thumbprint seals.
    case pactSealed
    /// A set is logged in the app (not from the lock screen, which cannot play sound).
    case setLogged
    /// The set just logged is a personal record (instead of `setLogged`).
    case personalRecord
    /// Rest reaches zero while the app is in the foreground.
    case restOver
    /// One step of the result screen's count-up.
    case scoreTick
    /// The count-up lands (BOOM!): the result screen's final stamp.
    case resultStamp
    /// A pack is torn open.
    case packTorn
    /// A card turns over.
    case cardTurned
    /// A card's rarity is revealed (at the slap, `BBFXTime.impact`).
    case revealCommon, revealRare, revealEpic, revealLegendary
    /// A card goes up a star.
    case starUp
    /// A courtesy milestone appears.
    case milestone
    /// The icon-unlock sheet appears.
    case iconUnlocked
    /// The rest shield is switched on.
    case shieldOn
    /// A choice is picked (a coach, a tier, a body part, a tile, a chip): the hand's small sound.
    case choiceTapped
    /// A step forward: the big key of a step, a sheet confirmed.
    case stepForward
    /// A step back, a sheet dismissed.
    case stepBack
    /// TASK-031: any other key (level 4): pause, a stepper, swap, a link, a tab, a "+" key.
    case smallKey
    /// The week's plan has just been built and shown.
    case planBuilt
    /// START: the workout begins.
    case workoutStarted
    /// The workout is finished and the result begins.
    case workoutFinished
    /// A pack lands in view (a gift, the day's pack on the loot step).
    case packDropped
    /// A full-screen panel wipes in or out (the start of a workout, between result steps).
    case panelWipe

    var sound: SoundEffect {
        switch self {
        case .doorKicked: .doorKick
        case .brandSting: .logoSting
        case .pactSealed, .resultStamp: .stamp
        case .setLogged: .setLog
        case .personalRecord: .prHit
        case .restOver: .restBell
        case .scoreTick: .scoreTick
        case .packTorn: .packRip
        case .cardTurned: .cardFlip
        case .revealCommon: .revealCommon
        case .revealRare: .revealRare
        // DECISION: four rarities on three reveal steps plus the brand sting: epic takes the top impact sting
        // (reveal_legend) and a legendary card plays logo_sting INSTEAD of reveal_legend (never both: they would
        // overlap). The legendary pull is the rarest moment, so it gets the brand.
        case .revealEpic: .revealLegend
        case .revealLegendary: .logoSting
        case .starUp: .starUp
        case .milestone, .iconUnlocked: .fanfare
        case .shieldOn: .shieldOn
        case .choiceTapped: .uiTap
        case .stepForward: .uiNext
        case .stepBack: .uiBack
        case .smallKey: .uiSmall
        case .planBuilt: .planBuilt
        case .workoutStarted: .workoutStart
        case .workoutFinished: .workoutFinish
        case .packDropped: .packDrop
        case .panelWipe: .whoosh
        }
    }

    // DECISION: the new haptics. door kick heavy; set light; PR success (in place of the set's light one); rest over
    // heavy; the final stamp heavy; the tear medium; the shield rigid ("metal"); the icon unlock success. None on the
    // brand sting (it follows the kick's), the tick (20 a second would be a buzz) and the card turn (the reveal's
    // impact haptic follows 0.16–0.26 s later). Existing: the pact's `.success`, the reveal clock's impact (reveals and
    // star-up), the coach interrupt's light impact (milestones).
    var haptic: MomentHaptic {
        switch self {
        case .doorKicked: .heavy
        case .brandSting: .none
        case .pactSealed: .existing
        case .setLogged: .light
        case .personalRecord: .success
        case .restOver: .heavy
        case .scoreTick: .none
        case .resultStamp: .heavy
        case .packTorn: .medium
        case .cardTurned: .none
        case .revealCommon, .revealRare, .revealEpic, .revealLegendary: .existing
        case .starUp: .existing
        case .milestone: .existing
        case .iconUnlocked: .success
        case .shieldOn: .rigid
        case .choiceTapped: .light
        case .stepForward: .medium
        case .stepBack: .light
        // TASK-031: the smallest keys may go unfelt; the few that matter mid-set add a light one (`BBKeySound.smallFelt`).
        case .smallKey: .none
        case .planBuilt: .success
        case .workoutStarted: .heavy
        case .workoutFinished: .success
        case .packDropped: .medium
        case .panelWipe: .none
        }
    }

    /// The reveal moment of a card's rarity.
    static func reveal(_ rarity: Rarity) -> SoundMoment {
        switch rarity {
        case .common: .revealCommon
        case .rare: .revealRare
        case .epic: .revealEpic
        case .legendary: .revealLegendary
        }
    }
}
