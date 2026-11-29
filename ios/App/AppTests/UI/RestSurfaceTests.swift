// SPDX-License-Identifier: AGPL-3.0-only
import UIKit
import XCTest

/// Samples the clock's actual colour in SpringBoard, independently of the ActivityKit stale callback.
/// TASK-027: the clock is a ladder. At the rest's end it turns from lime to paper white (the time the set should take,
/// 10 s under `-training-system-rest`), then yellow (RUNNING LATE), then on DRILL and SAVAGE red (LATE, 10 s later
/// under the flag; 2 min in the app). CHILL stays yellow.
@MainActor
final class RestSurfaceTests: XCTestCase {
    private enum Surface: String { case lock = "LOCK", island = "ISLAND" }
    private enum Over: String { case red = "red", yellow = "yellow" }
    private var tag = ""
    private struct Colours { let green: Int, red: Int, yellow: Int, paper: Int
        func over(_ kind: Over) -> Int { kind == .red ? red : yellow }
    }

    /// CHILL: both the cover sheet and the island turn white at zero, then yellow, and stay yellow.
    func testLiveRestInSpringBoard() throws {
        try liveRest(tier: "chill", over: .yellow, surfaces: [.lock, .island])
    }

    /// DRILL goes on to red (island only; the cover sheet path is the same code as CHILL's).
    func testLiveRestOvertimeRedOnDrill() throws {
        try liveRest(tier: "drill", over: .red, surfaces: [.island])
    }

    private func liveRest(tier: String, over kind: Over, surfaces: [Surface]) throws {
        continueAfterFailure = false
        tag = tier.uppercased() + "_"
        let app = XCUIApplication()
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-shell-testing","-training-fresh","-training-system-rest","-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        let spring = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        press("onboarding.enter",app)
        press("onboarding.coach.next",app)
        press("onboarding.tier." + tier,app)
        let stamp = app.descendants(matching:.any)["onboarding.pact.stamp"].firstMatch
        XCTAssertTrue(stamp.waitForExistence(timeout:8))
        if !stamp.isHittable { app.swipeUp() }
        stamp.press(forDuration:2.8)
        let permission = spring.alerts.firstMatch
        if permission.waitForExistence(timeout:2) {
            for label in ["Allow","Permitir","允许","允許"] where permission.buttons[label].exists {
                permission.buttons[label].tap(); break
            }
        }
        press("onboarding.skip",app)
        press("onboarding.skip.next",app)
        press("onboarding.week.finish",app)
        press("reward.close",app)
        press("home.start",app)
        for surface in surfaces {
            let tick = app.buttons["logger.nextSet"].firstMatch
            XCTAssertTrue(tick.waitForExistence(timeout:8))
            // On a fresh simulator, presenting SpringBoard's notification shade and its permission
            // alert can itself take longer than the 28-second rest. Extend through the actual controls.
            let additions = surface == .lock ? 3 : 0
            let duration = Double(28 + 15 * additions)
            let earliest = Date().addingTimeInterval(duration)
            tick.tap()
            let latest = Date().addingTimeInterval(duration)
            XCTAssertTrue(app.buttons["logger.rest.next"].waitForExistence(timeout:5))
            for _ in 0..<additions { press("logger.rest.more",app) }
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(spring.wait(for:.runningForeground,timeout:5))
            wait(1.1)
            if surface == .lock {
                spring.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.03)).press(forDuration:0.8)
                wait(0.65);keep(XCUIScreen.main.screenshot(),"ISLAND_expanded")
                spring.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.60)).tap()
                wait(0.45)
                let top = spring.coordinate(withNormalizedOffset:CGVector(dx:0.18,dy:0.005))
                top.press(forDuration:0.1,thenDragTo:spring.coordinate(withNormalizedOffset:CGVector(dx:0.21,dy:0.82)))
                wait(0.7)
                for title in ["Always Allow","Allow","Permitir","允许","始终允许","允許"] {
                    let button = spring.buttons[title].firstMatch
                    if button.exists && button.isHittable { button.tap(); break }
                }
                wait(0.65)
            }
            var running = XCUIScreen.main.screenshot()
            var stats = try colours(running,surface:surface,spring:spring)
            let loadedBy = min(Date().addingTimeInterval(5),earliest.addingTimeInterval(-6))
            while stats.green <= stats.over(kind) + 15 && Date() < loadedBy {
                wait(0.25)
                running = XCUIScreen.main.screenshot()
                stats = try colours(running,surface:surface,spring:spring)
            }
            keep(running,surface.rawValue + "_running")
            XCTAssertGreaterThan(stats.green,stats.over(kind) + 15,"No readable running clock on " + surface.rawValue)
            wait(max(0,earliest.addingTimeInterval(-4).timeIntervalSinceNow))
            let near = XCUIScreen.main.screenshot()
            keep(near,surface.rawValue + "_near_end")
            stats = try colours(near,surface:surface,spring:spring)
            XCTAssertGreaterThan(stats.green,stats.over(kind) + 15,"Clock turned \(kind.rawValue) before its deadline")
            wait(max(0,earliest.addingTimeInterval(-2).timeIntervalSinceNow))
            let notices = spring.buttons.matching(NSPredicate(format:"identifier == %@ AND label BEGINSWITH[c] %@", "ListCell","BARKBELL"))
            let initialNotices = surface == .lock ? notices.count : 0
            var firstOver: Date?, firstNotification: Date?
            var last = near
            repeat {
                last = XCUIScreen.main.screenshot()
                stats = try colours(last,surface:surface,spring:spring)
                if surface == .lock && firstNotification == nil && notices.count > initialNotices { firstNotification = Date() }
                if stats.paper > max(15,stats.green * 2) { firstOver = Date(); break }
                wait(0.16)
            } while Date() < latest.addingTimeInterval(2.3)
            keep(last,surface.rawValue + "_after_deadline")
            print("SYSTEM_DEADLINE tier=\(tier) surface=\(surface.rawValue) paper=\(stats.paper) green=\(stats.green) secondsAfterTapUpperBound=\(Date().timeIntervalSince(latest))")
            let observed = try XCTUnwrap(firstOver,"A suspended clock did not turn white at zero on " + surface.rawValue)
            XCTAssertGreaterThanOrEqual(observed.timeIntervalSince(earliest),-0.6)
            XCTAssertLessThanOrEqual(observed.timeIntervalSince(latest),2.3)
            if surface == .lock {
                let until = latest.addingTimeInterval(3.5)
                while firstNotification == nil && Date() < until {
                    if notices.count > initialNotices { firstNotification = Date() } else { wait(0.14) }
                }
                XCTAssertNotNil(firstNotification,"Local timer notification did not arrive at the same deadline")
                if let firstOver, let firstNotification {
                    let lag = firstOver.timeIntervalSince(firstNotification)
                    print("SYSTEM_OVER_VS_NOTIFICATION seconds=\(lag)")
                    XCTAssertLessThanOrEqual(lag,1.2)
                }
            }
            // The set's 10 s run out: yellow; on DRILL red 10 s after that (CHILL stays yellow).
            let setEnd = latest.addingTimeInterval(10)
            try waitForColour(.yellow, by: setEnd.addingTimeInterval(3), surface: surface, spring: spring, name: "_running_late")
            if kind == .red {
                try waitForColour(.red, by: setEnd.addingTimeInterval(13), surface: surface, spring: spring, name: "_late")
            } else {
                wait(max(0, setEnd.addingTimeInterval(12).timeIntervalSinceNow))
                let still = try colours(XCUIScreen.main.screenshot(),surface:surface,spring:spring)
                XCTAssertLessThan(still.red,still.yellow,"CHILL turned red")
            }
            let countingUp = XCUIScreen.main.screenshot()
            let continued = try colours(countingUp,surface:surface,spring:spring)
            XCTAssertGreaterThan(continued.over(kind),continued.green * 2 + 15)
            // The other tier's colour must not be what the surface shows.
            XCTAssertLessThan(continued.over(kind == .red ? .yellow : .red),continued.over(kind),"Wrong over-run colour for " + tier)
            keep(countingUp,surface.rawValue + "_overtime")
            if surface == .island {
                spring.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.03)).press(forDuration:0.9)
                wait(0.7);keep(XCUIScreen.main.screenshot(),"ISLAND_overtime_expanded")
            } else {
                let tree = XCTAttachment(string:spring.debugDescription)
                tree.name = "SpringBoard-at-deadline";tree.lifetime = .keepAlways;add(tree)
            }
            // Do not reactivate the host until its system surface has passed the time/colour assertion.
            app.activate()
            let over = app.buttons["logger.overtime.next"].firstMatch
            if over.exists && over.isHittable { over.tap() } else { press("logger.rest.next",app) }
            XCTAssertFalse(app.buttons["logger.rest.next"].exists)
        }
    }

    /// Waits (sampling) until `kind` is the surface's main colour; fails after `deadline`.
    private func waitForColour(_ kind: Over, by deadline: Date, surface: Surface, spring: XCUIApplication, name: String) throws {
        var shot = XCUIScreen.main.screenshot()
        var stats = try colours(shot,surface:surface,spring:spring)
        while stats.over(kind) <= max(15, stats.green * 2, stats.paper * 2) && Date() < deadline {
            wait(0.25)
            shot = XCUIScreen.main.screenshot()
            stats = try colours(shot,surface:surface,spring:spring)
        }
        keep(shot,surface.rawValue + name)
        XCTAssertGreaterThan(stats.over(kind), max(15, stats.green * 2, stats.paper * 2), "No \(kind.rawValue) on " + surface.rawValue)
    }

    private func press(_ id:String,_ app:XCUIApplication) {
        let element = app.buttons[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout:8),id)
        if !element.isHittable { app.swipeUp() }
        element.tap()
    }
    private func wait(_ seconds:TimeInterval) {
        if seconds > 0 { RunLoop.current.run(until:Date().addingTimeInterval(seconds)) }
    }
    private func keep(_ screenshot:XCUIScreenshot,_ name:String) {
        let item = XCTAttachment(screenshot:screenshot);item.name = tag + name;item.lifetime = .keepAlways;add(item)
    }
    private func colours(_ shot:XCUIScreenshot,surface:Surface,spring:XCUIApplication) throws -> Colours {
        let cg = try XCTUnwrap(shot.image.cgImage)
        let screen = spring.frame
        let region:CGRect
        if surface == .lock {
            // The workout timer occupies the right side of the lock-screen card. SpringBoard moves the
            // entire card upward when a notification arrives, so sample both positions without touching it.
            region = CGRect(x:screen.width * 0.70,y:screen.height * 0.54,width:screen.width * 0.24,height:screen.height * 0.34)
        } else {
            region = CGRect(x:screen.width * 0.50,y:screen.height * 0.012,width:screen.width * 0.23,height:screen.height * 0.045)
        }
        let scale = CGFloat(cg.width) / screen.width
        let crop = try XCTUnwrap(cg.cropping(to:region.applying(.init(scaleX:scale,y:scale)).integral))
        var data = [UInt8](repeating:0,count:crop.width * crop.height * 4)
        try data.withUnsafeMutableBytes { memory in
            let ctx = try XCTUnwrap(CGContext(data:memory.baseAddress,width:crop.width,height:crop.height,
                bitsPerComponent:8,bytesPerRow:crop.width * 4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(crop,in:CGRect(x:0,y:0,width:crop.width,height:crop.height))
        }
        var green=0,red=0,yellow=0,paper=0
        for i in stride(from:0,to:data.count,by:4) {
            let r=Int(data[i]),g=Int(data[i+1]),b=Int(data[i+2])
            if r>142 && r-g>85 && r-b>65 && abs(g-b)<58 { red += 1 }
            if g>135 && r<g+38 && r*2>g && b*2<g { green += 1 }
            // #FFD400 and its anti-aliased edges: red channel well above green, no blue (lime has r < g).
            if r>200 && g>140 && g<238 && b<90 && r-g>12 { yellow += 1 }
            // TASK-027 paper white #F3EBD3 (not the pure white of system text: blue stays well under red).
            if r>215 && g>205 && b>170 && b<230 && r-b>14 { paper += 1 }
        }
        return Colours(green:green,red:red,yellow:yellow,paper:paper)
    }
}
