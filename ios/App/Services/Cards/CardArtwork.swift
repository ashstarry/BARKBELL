// SPDX-License-Identifier: AGPL-3.0-only
import UIKit

/// Canonical Season 1 art in catalogue-number order. A missing image lets the host draw the printed card back and title.
enum CardArtwork {
    private static let names = [
        "card_001_barkbell_alpha",
        "card_002_squat_titan",
        "card_003_incline_phantom",
        "card_004_pr_high_roller",
        "card_005_immortal_furnace",
        "card_006_chrono_enforcer",
        "card_007_tonnage_colossus",
        "card_008_pack_jackpot",
        "card_009_glute_valkyrie",
        "card_010_bench_juggernaut",
        "card_011_lat_glider",
        "card_012_stairway_monk",
        "card_013_dawn_raider",
        "card_014_midnight_grinder",
        "card_015_friday_ironclad",
        "card_016_cable_virtuoso",
        "card_017_tabata_volt",
        "card_018_heavy_triple",
        "card_019_incline_cultist",
        "card_020_plate_hoarder",
        "card_021_phoenix_lifter",
        "card_022_full_body_blitz",
        "card_023_split_squat_saint",
        "card_024_monday_maverick",
        "card_025_boulder_delt",
        "card_026_superset_twins",
        "card_027_pivot_master",
        "card_028_zone_2_cruiser",
        "card_029_erg_viking",
        "card_030_deadlift_gravedigger",
        "card_031_warmup_scholar",
        "card_032_eight_hour_battery",
        "card_033_hybrid_athlete",
        "card_034_45_min_assassin",
        "card_035_stack_crusher",
        "card_036_drop_set_demon",
        "card_037_sleeve_buster",
        "card_038_abdominal_armor",
        "card_039_sunday_closer",
        "card_040_gym_bro_envoy",
        "card_041_empty_bar_rookie",
        "card_042_dumbbell_regular",
        "card_043_airplane_mode",
        "card_044_quad_igniter",
        "card_045_warmup_strider",
        "card_046_45lb_blue_plate",
        "card_047_micro_plate_2_5",
        "card_048_bar_hanger",
        "card_049_chalked_hands",
        "card_050_hydration_pitstop",
        "card_051_glute_activator",
        "card_052_posture_guardian",
        "card_053_jump_rope_tempo",
        "card_054_pin_note_pro",
        "card_055_streak_spark",
        "card_056_lunch_break_ninja",
        "card_057_calf_sculptor",
        "card_058_bass_boosted",
        "card_059_rack_re_racker",
        "card_060_see_you_tomorrow",
    ]

    static func name(for number: Int) -> String? {
        guard (1...names.count).contains(number) else { return nil }
        let name = names[number - 1]
        return UIImage(named: name) == nil ? nil : name
    }
}
