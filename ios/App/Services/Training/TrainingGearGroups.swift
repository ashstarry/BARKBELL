// SPDX-License-Identifier: AGPL-3.0-only
// Groups the openGym equipment values and machine-kinds.js kinds (at e4a68a94) for the "Where do you train?" step.
import Foundation

/// TASK-024: the equipment in groups a person recognises at a glance. The venue tiles (big gym, apartment, home)
/// light whole groups, the tags on the venue picture switch them (TASK-029, `VenueTag`), and the detailed 30-tile
/// grid stays for fine-tuning. Every group is made of real values only: openGym coarse equipment values (`TrainingSetup.equipment`),
/// openGym machine kinds (`TrainingSetup.machineKinds`, the ids of `MachineKinds.kinds`), or the cardio flag.
enum TrainingGearGroup: String, CaseIterable, Identifiable {
    case barbell, dumbbells, bench, cable, pinMachines, plateMachines, smith, pullUpBar, kettlebells, bands, cardio

    var id: String { rawValue }

    /// The coarse equipment values this group turns on.
    var equipment: [String] {
        switch self {
        case .barbell: ["barbell"]
        case .dumbbells: ["dumbbell"]
        case .bench: ["bench", "adjustable bench"]
        case .cable: ["cable"]
        case .pullUpBar: ["pull-up bar"]
        case .kettlebells: ["kettlebell"]
        case .bands: ["band"]
        case .pinMachines, .plateMachines, .smith, .cardio: []
        }
    }

    /// The openGym machine kinds this group turns on.
    // DECISION: openGym's kinds do not say pin-loaded or plate-loaded, so the split follows what a gym usually has:
    // the selectorized stack machines are "pin machines"; leg press, hack and pendulum squats, belt squat, hip
    // thrust, T-bar row and the sled (usually plate-loaded) are "plate machines", together with the back extension /
    // GHD bench and "all other machines", which are big-gym kit too (an apartment gym rarely has them).
    var machineKinds: [String] {
        switch self {
        case .pinMachines:
            ["leg-extension", "leg-curl", "calf-raise", "hip-abduction", "glute-machine", "chest-press", "pec-deck",
             "shoulder-press", "lateral-raise", "triceps-machine", "lat-pulldown", "seated-row", "biceps-curl",
             "assisted-pullup", "ab-machine"]
        case .plateMachines:
            ["leg-press", "hack-squat", "squat-machine", "belt-squat", "hip-thrust", "t-bar-row", "push-sled",
             "back-extension", "other"]
        case .smith: ["smith"]
        default: []
        }
    }

    /// How much of the group the setup has: none, part of it, or all of it.
    enum Fill: Equatable { case off, part(Int, of: Int), all }

    func fill(in setup: TrainingSetup) -> Fill {
        if self == .cardio { return setup.hasCardioEquipment ? .all : .off }
        // The bench group counts as lit with either bench (a flat bench alone is a bench).
        let items = (equipment.map { setup.equipment.contains($0) } + machineKinds.map { setup.machineKinds.contains($0) })
        if self == .bench { return items.contains(true) ? .all : .off }
        let lit = items.filter { $0 }.count
        return lit == 0 ? .off : lit == items.count ? .all : .part(lit, of: items.count)
    }

    func isLit(in setup: TrainingSetup) -> Bool { fill(in: setup) != .off }

    /// A tap on the group: any of it on turns it all off; none of it on turns it all on.
    func toggle(in setup: inout TrainingSetup) { set(!isLit(in: setup), in: &setup) }

    func set(_ on: Bool, in setup: inout TrainingSetup) {
        if self == .cardio { setup.hasCardioEquipment = on; return }
        if on {
            setup.equipment += equipment.filter { !setup.equipment.contains($0) }
            setup.machineKinds += machineKinds.filter { !setup.machineKinds.contains($0) }
        } else {
            setup.equipment.removeAll(where: equipment.contains)
            setup.machineKinds.removeAll(where: machineKinds.contains)
        }
    }

    /// The venue keys' starting points (each one only a start: the tags on the picture and the grid still switch
    /// items). TASK-029: big gym = everything but the Smith, with the eight machines every gym has; apartment = a
    /// bench-press station (the barbell group), cables, one chest press, cardio, dumbbells and bench, Smith off;
    /// home = dumbbells, bench and bands (pull-up bar and kettlebells off). The Smith starts off on purpose so a
    /// dark tag shows at once that the tags switch.
    static func preset(_ venue: String) -> (groups: [TrainingGearGroup], machineKinds: [String]) {
        switch venue {
        case "home": return ([.dumbbells, .bench, .bands], [])
        case "apartment": return ([.barbell, .cable, .cardio, .dumbbells, .bench], ["chest-press"])
        default: return ([.barbell, .dumbbells, .bench, .cable, .pullUpBar, .kettlebells, .bands, .cardio],
                         ["leg-press", "leg-extension", "leg-curl", "chest-press", "pec-deck", "shoulder-press",
                          "lat-pulldown", "seated-row"])
        }
    }

    /// Fills `setup` with a venue's preset (replacing what was chosen before).
    static func apply(venue: String, to setup: inout TrainingSetup) {
        let preset = preset(venue)
        setup.equipment = []
        setup.machineKinds = []
        setup.hasCardioEquipment = false
        for group in preset.groups { group.set(true, in: &setup) }
        setup.machineKinds += preset.machineKinds.filter { !setup.machineKinds.contains($0) }
    }
}
