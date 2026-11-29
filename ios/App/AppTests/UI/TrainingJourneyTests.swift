// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

@MainActor
final class TrainingJourneyTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(spanish: Bool = false, systemRest: Bool = false, region: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-shell-testing", "-training-fresh", systemRest ? "-training-system-rest" : "-training-fast-rest",
                               "-AppleLanguages", spanish ? "(es)" : "(en)", "-AppleLocale", region ?? (spanish ? "es_ES" : "en_US")]
        app.launch()
        return app
    }

    private func button(_ id: String, _ app: XCUIApplication) -> XCUIElement { app.buttons[id].firstMatch }
    private func find(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    private func reach(_ element: XCUIElement, _ app: XCUIApplication,
                       file: StaticString = #filePath, line: UInt = #line) {
        if !element.exists {
            XCTAssertTrue(element.waitForExistence(timeout: 8), "Missing " + element.description, file: file, line: line)
        }
        if element.isHittable { return }
        for _ in 0..<5 {
            if element.isHittable { return }
            app.swipeUp()
        }
        for _ in 0..<5 {
            if element.isHittable { return }
            app.swipeDown()
        }
        if !element.isHittable {
            capture("training_unreachable")
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "training-unreachable-hierarchy"; tree.lifetime = .keepAlways; add(tree)
        }
        XCTAssertTrue(element.isHittable, element.description, file: file, line: line)
    }
    private func tap(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let e = find(id, app)
        reach(e, app, file: file, line: line)
        e.tap()
    }
    /// A sheet button can already be addressable while the keyboard or the sheet is still moving.
    private func tapSettled(_ id: String, _ app: XCUIApplication) {
        let control = button(id, app)
        reach(control, app)
        var last = control.frame, stableSince = Date()
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = control.frame
            if frame != last { last = frame; stableSince = Date() }
            return control.isEnabled && control.isHittable && Date().timeIntervalSince(stableSince) >= 0.8
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 8), .completed)
        control.tap()
    }

    private func capture(_ name: String, _ spanish: Bool = false) {
        // The controls become accessible before a real entrance spring or sheet transition has finished.
        if name.hasPrefix("09") || name.hasPrefix("10_") || name == "12C_real_workout" {
            RunLoop.current.run(until:Date().addingTimeInterval(0.85))
        }
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = name + (spanish ? "_es" : "")
        item.lifetime = .keepAlways
        add(item)
    }
    private func clearCoach(_ app: XCUIApplication) {
        for id in ["logger.overtime.next","logger.coach.dismiss"] {
            let e = button(id, app)
            if e.exists && e.isHittable { e.tap(); return }
        }
    }
    private func sign(_ app: XCUIApplication, spanish: Bool, savage: Bool) {
        let first = find("onboarding.enter",app)
        if !first.waitForExistence(timeout: 30) {
            capture("training_launch")
            XCTFail("Fresh onboarding did not appear. " + app.debugDescription)
            return
        }
        reach(first, app)
        capture("01_opening",spanish)
        tap("onboarding.enter",app)
        tap("onboarding.coach.mack",app)
        capture("02_coaches",spanish)
        tap("onboarding.coach.next",app)
        tap(savage ? "onboarding.tier.savage" : "onboarding.tier.chill",app)
        let stamp = find("onboarding.pact.stamp",app)
        reach(stamp,app)
        capture(savage ? "03_pact" : "03_pact_chill",spanish)
        stamp.press(forDuration: 2.8)
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = system.alerts.firstMatch
        if alert.waitForExistence(timeout: 2) {
            for name in ["Allow","Permitir","Aceptar"] where alert.buttons[name].exists {
                alert.buttons[name].tap(); break
            }
        }
        XCTAssertTrue(find("onboarding.calibrate.next",app).waitForExistence(timeout: 8))
    }
    @discardableResult private func openPacks(_ app: XCUIApplication, expectedPacks: Int? = nil) -> Int {
        if button("reward.pack.tear",app).waitForExistence(timeout: 1) { tap("reward.pack.tear",app) }
        var flips = 0, opened = 0, inPack = 0, advertised = 0
        for _ in 0..<90 {
            if button("reward.done",app).exists { break }
            if button("reward.pack.flip",app).exists {
                if inPack == 0 {
                    let label = find("reward.pack.waiting",app).label
                    advertised = label.split(whereSeparator:{ !$0.isNumber }).compactMap { Int($0) }.last ?? 0
                    XCTAssertTrue((1...3).contains(advertised),label)
                }
                tap("reward.pack.flip",app); flips += 1; inPack += 1
            } else if button("reward.pack.next",app).exists {
                XCTAssertEqual(inPack,advertised)
                opened += 1; inPack = 0
                tap("reward.pack.next",app)
            }
            else if button("reward.star.continue",app).exists { tap("reward.star.continue",app) }
            else { XCTFail("No card action: " + app.debugDescription); return flips }
        }
        if let expectedPacks { XCTAssertEqual(opened,expectedPacks) }
        tap("reward.done",app)
        return flips
    }

    func testWeightPadDecimalKeyInUSAndMexico() {
        for region in ["en_US", "es_MX"] {
            let spanish = region == "es_MX"
            let app = launch(spanish: spanish, region: region)
            sign(app, spanish: spanish, savage: false)
            tap("onboarding.skip",app)
            tap("onboarding.skip.next",app)
            tap("onboarding.week.finish",app)
            tapSettled("reward.close", app)
            // Let the cover dismissal reveal Home before issuing any scrolling gestures.
            let start = button("home.start", app)
            let homeReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                start.exists && start.isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [homeReady], timeout: 8), .completed)
            tap("home.start",app)
            tap("logger.weight",app)
            tap("logger.input.clear",app)
            let input = app.textFields["logger.input.value"].firstMatch
            input.tap()
            input.typeText("44")
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            // Native decimal pad: fourth row, left key. Exercise the key itself rather than injecting a period.
            keyboard.coordinate(withNormalizedOffset: CGVector(dx: 1.0/6, dy: 0.865)).tap()
            input.typeText("5")
            let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "44.5"), object: input)
            XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 5), .completed, "\(region) decimal key")
            capture("weight_pad_" + region)
            app.terminate()
        }
    }

    func testFreshEnglishWorkoutAndRewards() { full(spanish: false) }
    func testFreshSpanishWorkoutAndRewards() { full(spanish: true) }

    private func full(spanish: Bool) {
        let app = launch(spanish: spanish)
        sign(app,spanish: spanish,savage: true)
        capture("04A1_calibrate",spanish)
        tap("onboarding.calibrate.next",app)
        let focus = find("onboarding.focus.chest",app)
        if focus.exists { reach(focus,app); focus.tap() }
        capture("04A2_focus",spanish)
        tap("onboarding.focus.next",app)
        tap("onboarding.venue.gym",app)
        capture("04B_venue",spanish)
        tap("onboarding.gear",app)
        let gear = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "onboarding.gear."))
        XCTAssertGreaterThanOrEqual(gear.count, 30)
        capture("04B2_gear",spanish)
        tap("onboarding.gear.done",app)
        tap("onboarding.venue.next",app)
        tap("onboarding.cardio.little",app)
        capture("04C_week",spanish)
        tap("onboarding.week.finish",app)
        XCTAssertTrue(button("reward.pack.tear",app).waitForExistence(timeout: 12))
        capture("04C_starter",spanish)
        XCTAssertEqual(openPacks(app), 9)
        reach(find("home.start",app),app)
        capture("05_home",spanish)
        tap("home.start",app)
        reach(find("logger.swap",app),app)
        capture("09_logger",spanish)
        tap("logger.detail",app)
        XCTAssertTrue(find("detail.youtube",app).waitForExistence(timeout: 8))
        capture("10_exercise",spanish)
        tap("detail.close",app)
        tap("logger.swap",app)
        reach(find("logger.swap.option.0",app),app)
        capture("09_swap",spanish)
        tap("logger.swap.option.0",app)
        if button("logger.swap.confirm",app).exists { tap("logger.swap.confirm",app) }
        tap("logger.reps",app)
        let input = app.textFields["logger.input.value"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        let original = input.value as? String ?? "8"
        tap("logger.input.clear",app)
        var typed = ""
        for digit in "1950" {
            input.typeText(String(digit))
            typed.append(digit)
            let visibleValue = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", typed), object: input)
            XCTAssertEqual(XCTWaiter.wait(for: [visibleValue], timeout: 4), .completed,
                           "The number pad must show each entered digit, including the trailing zero")
        }
        XCTAssertEqual(input.value as? String,"1950")
        tapSettled("logger.input.save", app)
        reach(find("logger.typo.edit",app),app)
        capture("09_typo",spanish)
        tap("logger.typo.edit",app)
        tap("logger.input.clear",app)
        let correction = app.textFields["logger.input.value"].firstMatch
        correction.tap()
        correction.typeText(original)
        let corrected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", original), object: correction)
        XCTAssertEqual(XCTWaiter.wait(for: [corrected], timeout: 4), .completed)
        XCTAssertTrue(button("logger.input.save",app).isEnabled)
        tapSettled("logger.input.save", app)
        let resting = find("logger.rest.next",app).waitForExistence(timeout: 8)
        if !resting {
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "corrected-set-state"; hierarchy.lifetime = .keepAlways; add(hierarchy)
            capture("09_corrected_set_state",spanish)
        }
        XCTAssertTrue(resting)
        capture("09_rest",spanish)
        XCTAssertTrue(button("logger.overtime.next",app).waitForExistence(timeout: 42), "Real two-second rest plus 30 seconds of overtime")
        capture("09_overtime_savage",spanish)
        tap("logger.overtime.next",app)
        if !button("logger.nextSet",app).exists { tap("logger.nextExercise",app) }
        tap("logger.fail",app)
        tap("logger.fail.confirm",app)
        let care = button("logger.coach.dismiss",app)
        if care.waitForExistence(timeout: 2) { capture("09_coach_care",spanish); clearCoach(app) }
        var work = 0
        var lastLogged = Date()
        // Use real elapsed intervals so successive rows qualify for the production pack rules.
        // The independent fast-log test checks the opposite case against the same engine.
        executionTimeAllowance = 1_200
        for _ in 0..<75 {
            clearCoach(app)
            if button("logger.nextSet",app).exists {
                let earliest = lastLogged.addingTimeInterval(20.5)
                if earliest > Date() { RunLoop.current.run(until: earliest) }
                clearCoach(app)
                tap("logger.nextSet",app)
                lastLogged = Date()
                if button("logger.typo.keep",app).exists { tap("logger.typo.keep",app) }
                work += 1
            } else if button("logger.nextExercise",app).exists {
                tap("logger.nextExercise",app)
            } else { break }
        }
        XCTAssertGreaterThan(work,0)
        XCTAssertFalse(button("logger.nextSet",app).exists)
        XCTAssertFalse(button("logger.nextExercise",app).exists)
        tap("logger.cardio",app)
        capture("09B_cardio",spanish)
        tap("cardio.mode.tabata",app)
        capture("09B_tabata",spanish)
        tap("cardio.mode.emom",app)
        tap("cardio.startPause",app)
        let active = find("cardio.phase",app)
        XCTAssertTrue(active.waitForExistence(timeout: 5))
        capture("09B_emom",spanish)
        tap("cardio.done",app)
        tap("reward.workout.next",app)
        tap("reward.payout.next",app)
        let wrappers = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reward.loot.pack."))
        XCTAssertTrue(wrappers.firstMatch.waitForExistence(timeout: 8))
        let packs = wrappers.count
        XCTAssertGreaterThan(packs,0)
        // One workout pack of 1–3 cards plus any record / deck / rank packs: flip exactly the cards each wrapper shows.
        let cards = (0..<packs).map { i -> Int in
            let value = wrappers.element(boundBy: i).value as? String ?? ""
            return Int(value.split(whereSeparator: { !$0.isNumber }).first ?? "") ?? 0
        }
        XCTAssertTrue(cards.allSatisfy { (1...3).contains($0) }, "\(cards)")
        capture("12C_real_workout",spanish)
        tap("reward.loot.openAll",app)
        XCTAssertEqual(openPacks(app,expectedPacks:packs), cards.reduce(0,+))
        XCTAssertTrue(app.staticTexts[spanish ? "ÁLBUM" : "BINDER"].waitForExistence(timeout: 8))
        capture("13A_real_binder",spanish)
    }

    func testSkipAndCompleteSetupWithoutSecondGift() {
        let app = launch()
        sign(app,spanish:false,savage:false)
        tap("onboarding.skip",app)
        reach(find("onboarding.skip.next",app),app)
        capture("SKIP_board")
        tap("onboarding.skip.next",app)
        tap("onboarding.week.finish",app)
        XCTAssertTrue(button("reward.pack.tear",app).waitForExistence(timeout: 10))
        XCTAssertEqual(openPacks(app),9)
        reach(find("home.finishSetup",app),app)
        capture("05_setup_sticker")
        tap("home.finishSetup",app)
        tap("onboarding.calibrate.next",app)
        tap("onboarding.focus.next",app)
        tap("onboarding.venue.next",app)
        tap("onboarding.week.finish",app)
        XCTAssertTrue(find("home.start",app).waitForExistence(timeout: 8))
        XCTAssertFalse(find("home.finishSetup",app).exists)
        XCTAssertFalse(find("reward.pack.tear",app).exists)
        tap("home.quick",app)
        tap("quick.minutes.20",app)
        capture("05_quick")
        tap("quick.start",app)
        tap("logger.nextSet",app)
        XCTAssertTrue(button("logger.overtime.next",app).waitForExistence(timeout: 43))
        capture("09_overtime_chill")
        tap("logger.overtime.next",app)
        tap("logger.finish",app)
        reach(find("logger.exit.unwell",app),app)
        capture("09_abandon")
        tap("logger.exit.unwell",app)
        XCTAssertTrue(button("reward.workout.next",app).waitForExistence(timeout: 8))
        // After an unwell exit the coach offers the Rest Shield (docs/06 §5.4): raise three days.
        XCTAssertTrue(button("shield.offer.3",app).waitForExistence(timeout: 8))
        capture("12_shield_offer")
        tap("shield.offer.3",app)
        XCTAssertTrue(button("shield.offer.3",app).waitForNonExistence(timeout: 5))
        reach(find("reward.workout.next",app),app)
    }

    func testWorkoutAndCoachFacesInEnglishAndSpanish() {
        for spanish in [false,true] {
            let app = launch(spanish: spanish)
            sign(app,spanish: spanish,savage: true)
            tap("onboarding.skip",app)
            tap("onboarding.skip.next",app)
            tap("onboarding.week.finish",app)
            tap("reward.close",app)
            tap("home.start",app)
            reach(find("logger.nextSet",app),app)
            capture("09_face_workout",spanish)
            tap("logger.nextSet",app)
            XCTAssertTrue(button("logger.overtime.next",app).waitForExistence(timeout: 44))
            capture("09_face_overtime",spanish)
            tap("logger.overtime.next",app)
            if !button("logger.nextSet",app).exists { tap("logger.nextExercise",app) }
            tap("logger.fail",app)
            tap("logger.fail.confirm",app)
            XCTAssertTrue(button("logger.coach.dismiss",app).waitForExistence(timeout: 8))
            capture("09_face_care",spanish)
            tap("logger.coach.dismiss",app)
            inspectRemainingControls(app,spanish:spanish)
            app.terminate()
        }
    }

    func testRecordedTrendAndChargingCard() {
        // The four-week fixture provides an actual multi-session strength trend and an equipped cardio card.
        let sample = launch()
        tap("onboarding.sampleGym",sample)
        tap("coachSettings",sample)
        let sound = sample.buttons.matching(NSPredicate(format:"label BEGINSWITH[c] %@", "Sound")).firstMatch
        reach(sound,sample); sound.tap()
        XCTAssertTrue(sample.sliders.firstMatch.waitForExistence(timeout:5))
        capture("08_voice")
        // Close the Sound sheet, then Coach & settings, each by its own key's identifier.
        tap("settings.sound.close",sample)
        tap("settings.close",sample)
        tap("home.exercise.3593",sample)
        reach(find("detail.youtube",sample),sample)
        RunLoop.current.run(until:Date().addingTimeInterval(0.85))
        sample.swipeUp()
        reach(sample.staticTexts["EST. 1-REP MAX"].firstMatch,sample)
        capture("10_trend")
        tap("detail.close",sample)
        tap("home.cardio",sample)
        tap("cardio.mode.incline",sample)
        tap("12-3-30",sample)
        RunLoop.current.run(until:Date().addingTimeInterval(0.5))
        sample.swipeUp()
        let charging = sample.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@", "Incline Phantom")).firstMatch
        reach(charging,sample)
        capture("09B_deck_card")
        sample.terminate()
    }

    private func inspectRemainingControls(_ app: XCUIApplication, spanish: Bool) {
        let closeName = spanish ? "Cerrar" : "Close"
        tap("logger.addSet",app)
        capture("09_added_set",spanish)
        tap("logger.weight",app)
        reach(app.textFields["logger.input.value"].firstMatch,app)
        capture("09_set_editor",spanish)
        tap(closeName,app)
        tap("logger.note",app)
        let note = find("logger.note.value",app)
        reach(note,app); note.tap()
        note.typeText(spanish ? "Banco en la segunda marca." : "Bench on the second mark.")
        capture("09_pinned_note",spanish)
        tap("logger.note.save",app)
        tap("logger.swap",app)
        tap("logger.swap.option.0",app)
        reach(find("logger.swap.confirm",app),app)
        capture("09_swap_logged",spanish)
        tap("logger.swap.confirm",app)
        tap("logger.exercises",app)
        let entries = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","logger.exercise."))
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout:5))
        capture("09_exercises",spanish)
        let ids = entries.allElementsBoundByIndex.map(\.identifier)
        let machine = ["0585","0586","1439","0605"].map { "logger.exercise." + $0 }.first { ids.contains($0) }
        if let machine {
            tap(machine,app)
            tap("logger.swap",app)
            tap("logger.swap.missing",app)
            reach(find("logger.swap.option.0",app),app)
            capture("09_missing_machine",spanish)
            tap("logger.swap.option.0",app)
            if button("logger.swap.confirm",app).exists { tap("logger.swap.confirm",app) }
        } else { tap(closeName,app) }
        tap("logger.finish",app)
        tap("logger.exit.unwell",app)
        // The Rest Shield offer that follows an unwell exit: not now.
        if button("shield.offer.no",app).waitForExistence(timeout: 5) { tap("shield.offer.no",app) }
        reach(find("reward.workout.next",app),app)
        tap("reward.close",app)
        tap("home.cardio",app)
        tap("cardio.mode.resistance",app)
        capture("09B_resistance",spanish)
        tap("cardio.machine",app)
        let machines = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","cardio.machine."))
        XCTAssertTrue(machines.firstMatch.waitForExistence(timeout:5))
        capture("09B_machines",spanish)
        machines.firstMatch.tap()
        tap("cardio.startPause",app)
        RunLoop.current.run(until:Date().addingTimeInterval(1.2))
        tap("cardio.startPause",app)
        capture("09B_paused",spanish)
        tap("cardio.done",app)
        XCTAssertTrue(button("reward.workout.next",app).waitForExistence(timeout:8))
    }

    func testIncompletePactResumesWithoutCreatingAProfile() {
        let app = launch()
        tap("onboarding.enter",app)
        tap("onboarding.coach.roxie",app)
        tap("onboarding.coach.next",app)
        XCTAssertTrue(find("onboarding.pact.stamp",app).waitForExistence(timeout: 8))
        app.terminate()
        app.launchArguments.removeAll { $0 == "-training-fresh" }
        app.launch()
        XCTAssertTrue(find("onboarding.pact.stamp",app).waitForExistence(timeout: 10))
        XCTAssertFalse(find("home.start",app).exists)
        // Leave this isolated in-memory gym at fresh launch for the legacy shell smoke tests.
        app.terminate()
        app.launchArguments.append("-training-fresh")
        app.launch()
        XCTAssertTrue(find("onboarding.enter",app).waitForExistence(timeout: 8))
    }
}
