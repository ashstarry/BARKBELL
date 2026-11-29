// SPDX-License-Identifier: AGPL-3.0-only
import CoreGraphics
import Foundation

/// TASK-029: the switches drawn on the venue picture. Each tag stands on its own piece of equipment and turns gear
/// groups (`TrainingGearGroup`, the data the planner understands) on and off; the machines tag has its own rule
/// (`VenueMachines`).
enum VenueTag: String, CaseIterable, Identifiable {
    case racks, benchPress, smith, cables, pullUpBar, machines, cardio, dumbbellsBench, kettlebells, bands

    var id: String { rawValue }

    /// The gear groups the tag switches.
    // DECISION: BENCH PRESS (the apartment's barbell on two posts over a flat bench) is the barbell group, like
    // RACKS & BARBELLS in the big gym; in an apartment the plan swaps rack-only barbell lifts for the nearest move
    // without the barbell (`TrainingStore.rackOnly`), so barbell pressing stays and squats come off the Smith.
    var groups: [TrainingGearGroup] {
        switch self {
        case .racks, .benchPress: [.barbell]
        case .smith: [.smith]
        case .cables: [.cable]
        case .pullUpBar: [.pullUpBar]
        case .machines: [.pinMachines, .plateMachines]
        case .cardio: [.cardio]
        case .dumbbellsBench: [.dumbbells, .bench]
        case .kettlebells: [.kettlebells]
        case .bands: [.bands]
        }
    }

    /// String-catalog key of the tag's name (the machines tag builds its own, with the count).
    var titleKey: String {
        switch self {
        case .smith: "Smith"
        case .cables: "Cables"
        case .cardio: "Cardio"
        case .pullUpBar: "Pull-up bar"
        case .kettlebells: "Kettlebells"
        case .bands: "Bands"
        default: "venue.tag." + rawValue
        }
    }

    func isOn(in setup: TrainingSetup) -> Bool {
        self == .machines ? VenueMachines.count(in: setup) > 0 : groups.contains { $0.isLit(in: setup) }
    }

    /// One tap: any of it on switches the tag's groups off, none of it on switches them on. Not for the machines
    /// tag (`VenueMachines.toggle`).
    func toggle(in setup: inout TrainingSetup) {
        let on = isOn(in: setup)
        for group in groups { group.set(!on, in: &setup) }
    }

    /// Where a tag stands on a venue's square picture: the centre of the piece of equipment it names, as fractions
    /// of the whole square picture (the frame crops a little top and bottom), and a small tilt.
    struct Spot { let tag: VenueTag; let x, y: CGFloat; let tilt: Double }

    /// The tags of each venue, placed by hand on `scene_*_sq` (1024 px squares; looked at one by one).
    static func spots(_ venue: String) -> [Spot] {
        switch venue {
        // The bench-press station (left), the Smith, one chest press, treadmill and bike, the twin-tower cable
        // crossover (front left), the dumbbell rack with its bench (front right).
        case "apartment": [
            Spot(tag: .smith, x: 0.34, y: 0.20, tilt: -2),
            Spot(tag: .benchPress, x: 0.13, y: 0.27, tilt: 1.5),
            Spot(tag: .cardio, x: 0.80, y: 0.27, tilt: 2),
            Spot(tag: .machines, x: 0.56, y: 0.385, tilt: -1.5),
            Spot(tag: .cables, x: 0.25, y: 0.50, tilt: -1.5),
            Spot(tag: .dumbbellsBench, x: 0.74, y: 0.74, tilt: 1.5),
        ]
        // The doorway pull-up bar, bands on a wall hook, kettlebells on the floor, the incline bench and dumbbells.
        case "home": [
            Spot(tag: .pullUpBar, x: 0.22, y: 0.28, tilt: -2),
            Spot(tag: .bands, x: 0.84, y: 0.43, tilt: 2),
            Spot(tag: .kettlebells, x: 0.19, y: 0.755, tilt: -1.5),
            Spot(tag: .dumbbellsBench, x: 0.62, y: 0.875, tilt: 1.5),
        ]
        // Two power racks, the Smith, the twin-tower cable crossover, treadmills and a bike (back); the power tower
        // (left), three pin machines (middle), the dumbbell rack with a flat bench (front).
        default: [
            Spot(tag: .racks, x: 0.20, y: 0.205, tilt: -1.5),
            Spot(tag: .cables, x: 0.58, y: 0.205, tilt: 2),
            Spot(tag: .smith, x: 0.40, y: 0.35, tilt: -2),
            Spot(tag: .cardio, x: 0.82, y: 0.315, tilt: 1.5),
            Spot(tag: .pullUpBar, x: 0.15, y: 0.455, tilt: -1.5),
            Spot(tag: .machines, x: 0.64, y: 0.60, tilt: 1.5),
            Spot(tag: .dumbbellsBench, x: 0.55, y: 0.80, tilt: -1.5),
        ]
        }
    }
}

/// TASK-029: the MACHINES tag and the strip under the picture count the same machines: every openGym machine kind
/// of the pin- and plate-machine groups that is on (the Smith has its own tag).
enum VenueMachines {
    static let kinds = TrainingGearGroup.pinMachines.machineKinds + TrainingGearGroup.plateMachines.machineKinds

    static func on(in setup: TrainingSetup) -> [String] { setup.machineKinds.filter(kinds.contains) }
    static func count(in setup: TrainingSetup) -> Int { on(in: setup).count }

    /// The venue's starting machines (`TrainingGearGroup.preset`).
    static func defaults(_ venue: String) -> [String] { TrainingGearGroup.preset(venue).machineKinds }

    /// A tap on the MACHINES tag: with any machine on, all of them go off and the set is kept in `last`; with none
    /// on, the last set comes back (the first time, or when there is none, the venue's default set).
    static func toggle(in setup: inout TrainingSetup, last: inout [String]?) {
        let current = on(in: setup)
        if current.isEmpty {
            let restore = last.flatMap { $0.isEmpty ? nil : $0 } ?? defaults(setup.venue)
            setup.machineKinds += restore.filter { !setup.machineKinds.contains($0) }
        } else {
            last = current
            setup.machineKinds.removeAll(where: kinds.contains)
        }
    }
}
