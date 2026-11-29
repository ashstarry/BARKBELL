// SPDX-License-Identifier: AGPL-3.0-only
// WATCH-002 lab: compiled only into the paired-simulator rig's phone build (BARKBELL_WATCH_LAB=WATCH_LAB, Debug).
// It plays the probe's part for the watch team's scenarios against the REAL store: it seeds the scenario's workout
// through the store's own plan and start (no fake port), and writes the rig's evidence files. No fault injection.
#if WATCH_LAB
    import BarkbellData
    import Foundation
    import SwiftData
    import WatchLink

    @MainActor enum WatchWireLab {
        private static var args: [String] { ScenarioArguments.current }
        private static func value(_ key: String) -> String? {
            guard let i = args.firstIndex(of: key), args.indices.contains(i + 1) else { return nil }
            return args[i + 1]
        }

        /// Runs once at launch, before the host activates.
        static func prepare(_ service: PhoneWatchService) {
            if let audit = value("--audit") {
                Task { await service.host.channel.health.inspect(externalID: audit) }
            }
            guard let tag = value("--live-scenario"), let store = service.training else { return }
            let scenario = value("--case") ?? "log-on-watch"
            service.host.labMirror = { args.contains("--exercise-health") }
            // G3: the phone's own Health writer takes part (it must defer to the watch's workout, not add a second).
            if args.contains("--exercise-health") { UserDefaults.standard.set(true, forKey: "healthWriteEnabled") }
            service.host.labDidReceive = { input, _, _ in
                guard case .saved(let session, let workout, _) = input, session == service.port.snapshot.session else {
                    return
                }
                let owner = "\(service.port.healthRecordOwner(for: session).rawValue) \(session.uuidString) \(workout.uuidString)"
                write(owner, to: tag + ".health-owner")
                // What the phone's own Health writer does with this session once the watch owns it.
                Task {
                    let message = await service.health?.write(session) ?? "no writer"
                    write(message + "\n" + records(service.container, session), to: tag + ".phone-health")
                }
            }
            do {
                try seed(store, service: service, tag: tag, scenario: scenario)
            } catch {
                Instrument.note("watchwire seed failed \(error)")
            }
        }

        private static func write(_ text: String, to name: String) {
            try? Data(text.utf8).write(to: URL.documentsDirectory.appending(path: name), options: .atomic)
        }

        private static func records(_ container: ModelContainer, _ session: UUID) -> String {
            let rows = (try? ModelContext(container).fetch(
                FetchDescriptor<HealthObservation>(predicate: #Predicate { $0.workoutID == session }))) ?? []
            return rows.map { "\($0.kind) \($0.sampleID?.uuidString ?? String($0.value))" }.sorted().joined(separator: "\n")
        }

        /// The probe's fixture, made of real things: a routine named after the run (three machine isolation moves,
        /// four working sets of 8 at 60 kg, so no warm-ups), today's calendar row pointing at it, the coach Roxie, a
        /// 3-second rest; then today's workout started through the store unless the case starts it itself.
        private static func seed(_ store: TrainingStore, service: PhoneWatchService, tag: String, scenario: String) throws {
            let second = args.contains("--second-workout")
            if let running = store.active, running.name == tag, !second { return }  // the same run, relaunched
            let ctx = ModelContext(store.container)
            ctx.autosaveEnabled = false
            if try store.profile(ctx) == nil {
                var setup = try store.existingSetup()
                setup.pactSigned = true
                setup.coachID = "roxie"
                setup.trainingDays = Array(1...7)
                setup.cardioPreference = "none"
                setup.weightUnit = "kg"
                store.chooseVenue("gym", in: &setup)
                try store.completeSetup(setup)
            }
            guard let profile = try store.profile(ctx) else { return }
            profile.coachID = "roxie"
            profile.tier = "drill"
            profile.languageCode = "en-US"
            profile.weightUnit = "kg"
            profile.voiceEnabled = false  // silent runs: no coach voice
            profile.restSeconds = scenario == "rest-adjusted-on-both" ? 10 : scenario.hasPrefix("undo-") ? 90 : 3
            // A clean history each run: earlier fixture workouts would move the prescription.
            for session in try ctx.fetch(FetchDescriptor<WorkoutSession>()) { ctx.delete(session) }
            for journal in try ctx.fetch(FetchDescriptor<ActiveTrainingJournal>()) { ctx.delete(journal) }
            let routine = Routine()
            routine.name = tag
            ctx.insert(routine)
            let single = scenario == "last-set-no-rest" || scenario == "finish-all-logged"
            // "walk-planned…": barbell squat, bench and row, so today's workout carries warm-up rows like a real plan.
            let moves = single ? ["4336"] : scenario.hasPrefix("walk-planned") ? ["0043", "0025", "0027"] : ["4336", "0584", "0596"]
            var timed: UUID?
            for (i, id) in moves.enumerated() {
                let slot = RoutineExercise()
                slot.position = i
                slot.targetSets = single ? 1 : 4
                slot.targetReps = 8
                slot.targetKg = 60
                if scenario == "timed-bodyweight" && i == 0 {
                    slot.exerciseID = "0463"
                    slot.targetReps = 40
                    slot.targetKg = nil
                    timed = slot.id
                } else {
                    slot.exerciseID = id
                }
                slot.routine = routine
                ctx.insert(slot)
            }
            let day = store.calendar.startOfDay(for: Date())
            let planned = try ctx.fetch(FetchDescriptor<PlannedWorkout>()).filter { store.calendar.isDate($0.day, inSameDayAs: day) }
            let row = planned.first ?? PlannedWorkout()
            if row.modelContext == nil {
                row.day = day
                ctx.insert(row)
            }
            for extra in planned.dropFirst() { ctx.delete(extra) }
            row.routine = routine
            row.status = "planned"
            row.workoutID = nil
            let (record, initial) = try store.program(ctx, profile.id)
            var program = initial
            if let timed { program.timedSlots.insert(timed) }
            try store.save(program, to: record, in: ctx)
            try ctx.save()
            // The watch still holds the deleted workout: the next idle placeholder must be newer than it.
            try store.editWatchIdle { $0.floor = Date() }
            try store.refresh()
            service.host.labResetBudget()
            let idle = ["start-from-phone", "start-from-watch", "widget-plan-changed"].contains(scenario)
            if !idle {
                let id = try store.startToday()
                // "…-logger": the phone app opens on the workout's logger (as a notice tap would) and stays there.
                if scenario.contains("-logger") {
                    UserDefaults.standard.set(id.uuidString, forKey: TrainingAppDelegate.pendingKey)
                }
                if scenario == "offline-log-replay" {
                    try store.watchTransaction(id, { _, s, _ in s.startedAt = Date().addingTimeInterval(-900) })
                }
            }
            service.port.invalidate()
            try? service.host.channel.connectivity.publish(WireCodec.encode(.snapshot(service.port.snapshot)))
            if scenario == "start-from-phone" {
                // The phone starts it, as a user would, once the link is up: snapshot, join and the watch wake follow.
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    _ = try? store.startToday()
                }
            }
        }
    }
#endif
