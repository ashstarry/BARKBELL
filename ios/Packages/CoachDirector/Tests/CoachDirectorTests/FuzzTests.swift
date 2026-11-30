// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

/// VOICE-003 (founder, 2026-11-30: no special or weird situation may throw the voice into disorder; it corrects
/// itself): thousands of random workouts of random taps, skips, switches, swaps, logs, pauses, time jumps, calls,
/// lost "finished" reports, broken files, mutes and leaving the flow, on the four shipped packs with their real clip
/// lengths. After every step: one clip at a time, the screen on the line being heard, the queue within its capacity;
/// at the end: nothing cut but by the user or the system, every breather kept, and, left alone, the coach idle again
/// with a clean plan.
final class FuzzTests: XCTestCase {
    struct Rand: RandomNumberGenerator {
        var dice: Dice
        mutating func next() -> UInt64 { dice.next() }
    }

    func testRandomSequencesAlwaysKeepTheRulesAndSettle() throws {
        let content = ScenarioTests.ios.appendingPathComponent("App/Resources/Content/line-packs")
        var packs: [Coach: LinePack] = [:]
        for coach in Coach.allCases {
            guard let raw = try? Data(contentsOf: content.appendingPathComponent("season1-\(coach.rawValue).json")) else {
                throw XCTSkip("no synced packs")
            }
            packs[coach] = try LinePack.load(raw)
        }
        let moves = [
            Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla", cue: .squat),
            Exercise(key: "bench_press", group: .push, en: "Bench press", es: "Press de banca", cue: .press),
            Exercise(key: "core", group: .isolation, en: "Plank", es: "Plancha", cue: .core),
            Exercise(key: "deadlift", group: .hinge, en: "Deadlift", es: "Peso muerto", cue: .hinge),
            Exercise(key: "tabata", group: .interval, en: "Tabata", es: "Tabata"),
        ]
        let sequences = 2000
        var steps = 0, heard = 0, dropped = 0, interrupted = 0, stopped = 0
        for n in 0..<sequences {
            var r = Rand(dice: Dice(seed: UInt64(7_000 + n)))
            let coach = Coach.allCases.randomElement(using: &r)!
            let language = Language.allCases.randomElement(using: &r)!
            let address: Address = language == .es ? Address.allCases.randomElement(using: &r)! : .neutral
            let s = Stage(packs[coach]!, coach: coach, tier: Tier.allCases.randomElement(using: &r)!, language: language,
                          address: address, talk: CoachSettings.Talk.allCases.randomElement(using: &r)!,
                          seed: UInt64(n), hasClip: { _ in Int.random(in: 0..<20, using: &r) != 0 })
            s.send(.workoutStarted(id: "w\(n)"))
            var setID = 0, done = 0, inWorkout = true, resting = false
            var move = moves[0]
            for _ in 0..<Int.random(in: 20...70, using: &r) {
                s.at(s.now + Double.random(in: 0.25...14, using: &r))
                steps += 1
                switch Int.random(in: 0..<20, using: &r) {
                case 0, 1:
                    move = moves.randomElement(using: &r)!
                    s.send(.exercisePreview(move))
                case 2:
                    move = moves.randomElement(using: &r)!
                    s.send(.exerciseSwapped(move))
                case 3, 4:
                    setID += 1
                    s.send(.setPulse(SetUnderWay(id: "s\(setID)", exercise: move, ordinal: setID % 4 + 1,
                                                 start: s.t.now, window: Double.random(in: 20...60, using: &r))))
                case 5, 6:
                    done += 1
                    var set = LoggedSet(exercise: move, kg: 60, reps: 8)
                    set.completedSets = done
                    set.plannedSets = 12
                    set.targetReps = 8
                    set.personalRecord = Bool.random(using: &r)
                    set.rpe = Int.random(in: 0..<8, using: &r) == 0 ? 10 : 8
                    s.send(.setLogged(set))
                    s.send(.restStarted(id: "r\(done)", duration: Double.random(in: 30...120, using: &r), heavy: false))
                    _ = s.d.handle(.liftingWindow(40))
                    resting = true
                case 7: if resting { s.send(.nextSetStarted); resting = false }
                case 8: s.send(.restPulse)
                case 9: s.send(.restEnded)
                case 10: s.send(.restDeadlineChanged(s.t.now.addingTimeInterval(Double.random(in: -10...60, using: &r))))
                case 11: s.send(.restOvertimeTick)
                case 12: s.send(.pauseChanged(Bool.random(using: &r)))
                case 13: s.systemStops("a call")
                case 14: s.loseNextReport = true
                case 15: s.breakNextFile = true
                case 16:
                    // A time jump (the app suspended, the clock moved).
                    s.t.seconds += Double.random(in: 30...600, using: &r)
                    s.pump()
                case 17:
                    if inWorkout {
                        s.userStops("ends the workout")
                        s.send(.workoutFinished(effectiveMinutes: 30))
                        inWorkout = false
                    } else {
                        s.reveal(.packOpened([PackResult.ordinary, .duplicate, .legendary].randomElement(using: &r)!))
                    }
                case 18:
                    if !inWorkout {
                        s.userStops("leaves the flow")
                        s.d.leftFlow()
                    } else {
                        s.send(.sleepKnown(hours: Double.random(in: 4...9, using: &r)))
                    }
                default:
                    s.userStops("mutes the coach")
                    s.d.settings.textOnly.toggle()
                }
                XCTAssertTrue(s.mismatches.isEmpty, "sequence \(n): \(s.mismatches.prefix(2))")
                XCTAssertLessThanOrEqual(s.queue.waiting.count, ChatterRules.queueCapacity)
            }
            // Left alone, it settles: nothing playing, nothing waiting, a clean plan.
            s.at(s.now + 120)
            XCTAssertTrue(s.idle, "sequence \(n): not idle after 2 minutes alone")
            XCTAssertLessThanOrEqual(s.d.clipEnds, s.t.now, "sequence \(n): a plan left in the future")
            s.assertNatural("sequence \(n)")
            heard += s.heard.count
            dropped += s.dropped.count
            interrupted += s.interrupted
            stopped += s.heard.filter(\.stopped).count - s.interrupted
        }
        print("VOICE003_FUZZ \(sequences) random sequences, \(steps) steps, \(heard) lines heard, \(dropped) dropped (stale, past their moment or over capacity), \(interrupted) stopped by the system, \(stopped) by the user")
    }
}
