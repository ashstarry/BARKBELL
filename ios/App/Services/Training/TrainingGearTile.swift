// SPDX-License-Identifier: AGPL-3.0-only
// Maps the founder-approved picker to openGym machine-kinds.js and equipment.js at e4a68a94.
import Foundation

struct TrainingGearTile: Identifiable {
    let id: String, artSlug: String
    let machine: Bool
    /// English label, from the string catalog (`gear.tile.<id>`).
    var labelEN: String { Self.label(id, language: "en") }
    /// Spanish label, from the string catalog (`gear.tile.<id>`).
    var labelES: String { Self.label(id, language: "es") }
    /// Catalog key of the tile's label.
    var labelKey: String { "gear.tile." + id }

    /// The label in one shipped language ("en" or "es"), read from that language's compiled table.
    static func label(_ id: String, language: String) -> String {
        let key = "gear.tile." + id
        let table = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        return table.localizedString(forKey: key, value: key, table: nil)
    }
    func isSelected(in setup: TrainingSetup) -> Bool {
        (machine ? setup.machineKinds : setup.equipment).contains(id)
    }
    func toggle(in setup: inout TrainingSetup) {
        if machine {
            if isSelected(in: setup) {
                setup.machineKinds.removeAll { $0 == id }
            } else {
                setup.machineKinds.append(id)
            }
        } else {
            if isSelected(in: setup) {
                setup.equipment.removeAll { $0 == id }
            } else {
                setup.equipment.append(id)
            }
        }
    }
    static let all: [Self] = [
        .init(id: "barbell", artSlug: "barbell_rack", machine: false),
        .init(id: "smith", artSlug: "smith", machine: true),
        .init(id: "kettlebell", artSlug: "kettlebells", machine: false),
        .init(id: "cable", artSlug: "cables", machine: false),
        .init(id: "pull-up bar", artSlug: "pullup_bar", machine: false),
        .init(id: "leg-press", artSlug: "leg_press", machine: true),
        .init(id: "hack-squat", artSlug: "hack_squat", machine: true),
        .init(id: "squat-machine", artSlug: "squat_machine", machine: true),
        .init(id: "belt-squat", artSlug: "belt_squat", machine: true),
        .init(id: "hip-thrust", artSlug: "hip_thrust", machine: true),
        .init(id: "leg-extension", artSlug: "leg_extension", machine: true),
        .init(id: "leg-curl", artSlug: "leg_curl", machine: true),
        .init(id: "calf-raise", artSlug: "calf_raise", machine: true),
        .init(id: "hip-abduction", artSlug: "hip_abductor", machine: true),
        .init(id: "glute-machine", artSlug: "glute_kickback", machine: true),
        .init(id: "chest-press", artSlug: "chest_press", machine: true),
        .init(id: "pec-deck", artSlug: "pec_deck", machine: true),
        .init(id: "shoulder-press", artSlug: "shoulder_press", machine: true),
        .init(id: "lateral-raise", artSlug: "lateral_raise", machine: true),
        .init(id: "triceps-machine", artSlug: "dip_machine", machine: true),
        .init(id: "lat-pulldown", artSlug: "lat_pulldown", machine: true),
        .init(id: "seated-row", artSlug: "seated_row", machine: true),
        .init(id: "t-bar-row", artSlug: "tbar_row", machine: true),
        .init(id: "biceps-curl", artSlug: "biceps_curl", machine: true),
        .init(id: "back-extension", artSlug: "back_extension", machine: true),
        .init(id: "band", artSlug: "bands", machine: false),
        .init(id: "assisted-pullup", artSlug: "assisted_pullup", machine: true),
        .init(id: "ab-machine", artSlug: "ab_machine", machine: true),
        .init(id: "push-sled", artSlug: "sled", machine: true),
        .init(id: "other", artSlug: "other", machine: true),
    ]
}
