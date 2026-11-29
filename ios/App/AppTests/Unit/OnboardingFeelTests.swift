// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import OpenGymCore
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-024: the logic that can go wrong without anyone seeing it. Who speaks on the coach step; which pages the
/// setup flow has and where back goes in each mode; which equipment groups each venue tile lights (and that they are
/// real openGym machine kinds); the venue picture's tags (TASK-029); the cardio minutes reaching the plan.
final class OnboardingFeelTests: XCTestCase {

    // MARK: the coach picker speaks once

    func testCoachPickerSpeaksOnArrivalOnceAndOnEachNewChoice() {
        var turns = AuditionTurns()
        XCTAssertTrue(turns.arrive(selected: "mack"), "the selected coach speaks by themselves on arrival")
        XCTAssertFalse(turns.arrive(selected: "mack"), "only once per visit")
        XCTAssertFalse(turns.tap("mack"), "a coach who has spoken does not repeat")
        XCTAssertTrue(turns.tap("roxie"), "another coach cuts in and speaks")
        XCTAssertFalse(turns.tap("roxie"))
        XCTAssertTrue(turns.tap("mack"), "chosen away and back again: speaks again")
        XCTAssertEqual(turns.last, "mack")
    }

    func testATapBeforeTheArrivalPauseWinsAndTheArrivalStaysQuiet() {
        var turns = AuditionTurns()
        XCTAssertTrue(turns.tap("vera"))
        XCTAssertFalse(turns.arrive(selected: "vera"), "the arrival must not repeat the coach just tapped")
        var fresh = AuditionTurns()
        XCTAssertTrue(fresh.arrive(selected: "rocco"), "a new visit starts over")
    }

    // MARK: the setup flow's two modes

    func testFirstRunStepsCountAndBack() {
        let flow = SetupFlow(resuming: false)
        XCTAssertEqual(flow, .firstRun)
        XCTAssertEqual(flow.steps, [.coach, .pact, .calibrate, .focus, .venue])
        XCTAssertEqual(flow.total, 5)
        XCTAssertEqual(flow.number(of: .calibrate), 3)
        XCTAssertEqual(flow.number(of: .focus), 4)
        XCTAssertNil(flow.number(of: .week))
        XCTAssertEqual(flow.entry(remaining: 0), .opening)
        XCTAssertEqual(flow.back(from: .coach), .step(.opening))
        XCTAssertEqual(flow.back(from: .pact), .step(.coach))
        XCTAssertEqual(flow.back(from: .calibrate), .step(.pact))
        XCTAssertEqual(flow.back(from: .focus), .step(.calibrate))
        XCTAssertEqual(flow.back(from: .venue), .step(.focus))
        XCTAssertEqual(flow.back(from: .opening), .none)
        XCTAssertEqual(flow.back(from: .week), .none)
        XCTAssertTrue(SetupStep.allCases.allSatisfy(flow.allows))
    }

    /// Plan › New, Settings › You / New plan and Home's "finish setup": only the plan steps, counted 1–3, and back on
    /// the first one closes the flow. The splash, the coach and the pact are unreachable.
    func testReplanHasOnlyThePlanStepsAndBackClosesIt() {
        let flow = SetupFlow(resuming: true)
        XCTAssertEqual(flow, .replan)
        XCTAssertEqual(flow.steps, [.calibrate, .focus, .venue])
        XCTAssertEqual(flow.total, 3)
        XCTAssertEqual(flow.number(of: .calibrate), 1)
        XCTAssertEqual(flow.number(of: .venue), 3)
        XCTAssertEqual(flow.back(from: .calibrate), .close)
        XCTAssertEqual(flow.back(from: .focus), .step(.calibrate))
        XCTAssertEqual(flow.back(from: .venue), .step(.focus))
        XCTAssertEqual(flow.back(from: .week), .none)
        XCTAssertEqual(flow.entry(remaining: 0), .calibrate)
        XCTAssertEqual(flow.entry(remaining: 3), .calibrate)
        XCTAssertEqual(flow.entry(remaining: 2), .focus)
        XCTAssertEqual(flow.entry(remaining: 1), .venue)
        for step in [SetupStep.opening, .coach, .pact, .skip] {
            XCTAssertFalse(flow.allows(step), "a replan must never resume on \(step)")
            XCTAssertNil(flow.number(of: step))
        }
        // Walking back from any plan step never leaves the plan steps.
        for start in flow.steps {
            var step = start
            while case .step(let previous) = flow.back(from: step) {
                XCTAssertTrue(flow.steps.contains(previous), "\(start) walked back to \(previous)")
                step = previous
            }
            XCTAssertEqual(flow.back(from: step), .close)
        }
    }

    // MARK: where you train

    func testGearGroupsAreRealMachineKindsAndCoverEveryTileOnce() throws {
        let kinds = Set(try MachineKinds().kinds.map(\.id))
        for group in TrainingGearGroup.allCases {
            for kind in group.machineKinds { XCTAssertTrue(kinds.contains(kind), "\(group): \(kind) is not an openGym kind") }
            XCTAssertFalse(group.equipment.contains { MachineKinds.equipment.contains($0) },
                           "\(group): machine equipment values go through machine kinds")
        }
        for tile in TrainingGearTile.all {
            let owners = TrainingGearGroup.allCases.filter {
                tile.machine ? $0.machineKinds.contains(tile.id) : $0.equipment.contains(tile.id)
            }
            XCTAssertEqual(owners.count, 1, "tile \(tile.id) belongs to \(owners)")
        }
    }

    /// TASK-029: what each venue starts with: the tags on its picture (SMITH dark on both gyms, KETTLEBELLS and
    /// PULL-UP BAR dark at home), the default machines, and a real week from each.
    @MainActor func testVenueDefaultsTagsAndMachines() throws {
        let (_, _, store) = try Self.store()
        func venue(_ name: String) -> (TrainingSetup, on: Set<VenueTag>, off: Set<VenueTag>) {
            var setup = TrainingSetup()
            store.chooseVenue(name, in: &setup)
            let tags = VenueTag.spots(name).map(\.tag)
            return (setup, Set(tags.filter { $0.isOn(in: setup) }), Set(tags.filter { !$0.isOn(in: setup) }))
        }
        let gym = venue("gym")
        XCTAssertEqual(gym.on, [.racks, .cables, .pullUpBar, .machines, .cardio, .dumbbellsBench])
        XCTAssertEqual(gym.off, [.smith])
        XCTAssertEqual(Set(VenueMachines.on(in: gym.0)), ["leg-press", "leg-extension", "leg-curl", "chest-press",
                                                         "pec-deck", "shoulder-press", "lat-pulldown", "seated-row"])
        XCTAssertFalse(gym.0.machineKinds.contains("smith"))

        let apartment = venue("apartment")
        XCTAssertEqual(apartment.on, [.benchPress, .cables, .machines, .cardio, .dumbbellsBench])
        XCTAssertEqual(apartment.off, [.smith])
        XCTAssertEqual(VenueMachines.on(in: apartment.0), ["chest-press"])
        XCTAssertTrue(apartment.0.equipment.contains("barbell"), "BENCH PRESS is the barbell group")
        XCTAssertFalse(apartment.0.equipment.contains("pull-up bar"))

        let home = venue("home")
        XCTAssertEqual(home.on, [.dumbbellsBench, .bands])
        XCTAssertEqual(home.off, [.kettlebells, .pullUpBar])
        XCTAssertEqual(Set(home.0.equipment), ["dumbbell", "bench", "adjustable bench", "band"])
        XCTAssertEqual(home.0.machineKinds, [])
        XCTAssertFalse(home.0.hasCardioEquipment)

        for (name, count) in [("gym", 7), ("apartment", 6), ("home", 4)] {
            XCTAssertEqual(VenueTag.spots(name).count, count, name)
            var setup = venue(name).0
            setup.trainingDays = [1, 3, 5]
            XCTAssertEqual(try store.previewWeek(setup).filter { !$0.exercises.isEmpty }.count, 3, name)
        }
    }

    /// A tag switches exactly its own groups, off and back on, and nothing else.
    func testATagTogglesExactlyItsGroups() {
        for venue in ["gym", "apartment", "home"] {
            for spot in VenueTag.spots(venue) where spot.tag != .machines {
                var setup = TrainingSetup()
                TrainingGearGroup.apply(venue: venue, to: &setup)
                let before = setup
                let others = TrainingGearGroup.allCases.filter { !spot.tag.groups.contains($0) }
                spot.tag.toggle(in: &setup)
                XCTAssertNotEqual(spot.tag.isOn(in: setup), spot.tag.isOn(in: before), "\(venue) \(spot.tag)")
                for group in others { XCTAssertEqual(group.fill(in: setup), group.fill(in: before), "\(venue) \(spot.tag) moved \(group)") }
                spot.tag.toggle(in: &setup)
                XCTAssertEqual(spot.tag.isOn(in: setup), spot.tag.isOn(in: before), "\(venue) \(spot.tag) back")
                XCTAssertEqual(setup.machineKinds.count, Set(setup.machineKinds).count, "no duplicates")
            }
        }
    }

    /// The MACHINES tag: off keeps the set, on brings it back; the first time (or after a venue change) the
    /// venue's default set. The Smith (its own tag) is never touched.
    func testMachinesTagOffAndRestore() {
        var setup = TrainingSetup()
        TrainingGearGroup.apply(venue: "gym", to: &setup)
        VenueTag.smith.toggle(in: &setup)
        var last: [String]?
        VenueMachines.toggle(in: &setup, last: &last)
        XCTAssertEqual(VenueMachines.count(in: setup), 0)
        XCTAssertFalse(VenueTag.machines.isOn(in: setup))
        XCTAssertTrue(setup.machineKinds.contains("smith"), "the Smith is not a machine of the MACHINES tag")
        VenueMachines.toggle(in: &setup, last: &last)
        XCTAssertEqual(Set(VenueMachines.on(in: setup)), Set(VenueMachines.defaults("gym")))

        // A picked set (from the grid) comes back after off / on.
        setup.machineKinds.removeAll { $0 == "pec-deck" || $0 == "leg-press" }
        setup.machineKinds.append("hack-squat")
        let picked = Set(VenueMachines.on(in: setup))
        VenueMachines.toggle(in: &setup, last: &last)
        XCTAssertEqual(VenueMachines.count(in: setup), 0)
        VenueMachines.toggle(in: &setup, last: &last)
        XCTAssertEqual(Set(VenueMachines.on(in: setup)), picked)
        XCTAssertEqual(setup.machineKinds.count, Set(setup.machineKinds).count, "no duplicates")

        // First time with nothing remembered: the venue's defaults.
        var apartment = TrainingSetup()
        apartment.venue = "apartment"
        TrainingGearGroup.apply(venue: "apartment", to: &apartment)
        apartment.machineKinds.removeAll()
        var none: [String]?
        VenueMachines.toggle(in: &apartment, last: &none)
        XCTAssertEqual(VenueMachines.on(in: apartment), ["chest-press"])
    }

    /// What reaches the planner: an apartment's BENCH PRESS keeps barbell pressing but no rack-only lift; the big
    /// gym keeps its barbell squat; the machines the tags switched off are not planned.
    @MainActor func testWhatReachesThePlanner() throws {
        let (_, _, store) = try Self.store()
        func planned(_ setup: TrainingSetup) throws -> [String] {
            var s = setup
            s.trainingDays = [1, 3, 5]
            return try store.previewWeek(s).flatMap { $0.exercises.map(\.id) }
        }
        var apartment = TrainingSetup()
        store.chooseVenue("apartment", in: &apartment)
        let flat = try planned(apartment)
        XCTAssertTrue(flat.contains("0025"), "barbell bench press stays: \(flat)")
        XCTAssertTrue(Set(flat).isDisjoint(with: TrainingStore.rackOnly), "no rack-only lift: \(flat)")
        VenueTag.smith.toggle(in: &apartment)
        XCTAssertTrue(Set(try planned(apartment)).isDisjoint(with: TrainingStore.rackOnly))

        var gym = TrainingSetup()
        store.chooseVenue("gym", in: &gym)
        let full = try planned(gym)
        XCTAssertTrue(full.contains("0043"), "a big gym has racks: \(full)")
        var lastMachines: [String]?
        VenueMachines.toggle(in: &gym, last: &lastMachines)
        let noMachines = try planned(gym)
        XCTAssertTrue(noMachines.allSatisfy { store.catalogue[$0]?.movement.equipment != "leverage machine" },
                      "machines off: \(noMachines)")
    }

    // MARK: cardio minutes

    @MainActor func testCardioMinutesReachThePlan() throws {
        XCTAssertEqual(TrainingStore.cardioOptions.map(TrainingStore.cardioMinutes), [0, 20, 40, 60])
        for (preference, minutes) in [("none", 0), ("little", 20), ("medium", 40), ("lot", 60)] {
            let (_, _, store) = try Self.store()
            var setup = try store.existingSetup()
            setup.pactSigned = true
            setup.trainingDays = [1, 3, 5]
            setup.cardioPreference = preference
            let preview = try store.previewWeek(setup).filter { !$0.exercises.isEmpty }
            XCTAssertEqual(preview.map(\.cardioMinutes), [minutes, minutes, minutes], preference)
            try store.completeSetup(setup)
            let planned = store.week.filter { !$0.exercises.isEmpty }
            XCTAssertFalse(planned.isEmpty)
            XCTAssertTrue(planned.allSatisfy { $0.cardioMinutes == minutes }, "\(preference): \(planned.map(\.cardioMinutes))")
        }
    }

    @MainActor private static func store() throws -> (ModelContainer, CardStore, TrainingStore) {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let now = Date(timeIntervalSince1970: 1_795_622_400)
        let cards = try CardStore(container: db, seed: 34, now: { now })
        return (db, cards, try TrainingStore(container: db, cards: cards, now: { now }))
    }
}
