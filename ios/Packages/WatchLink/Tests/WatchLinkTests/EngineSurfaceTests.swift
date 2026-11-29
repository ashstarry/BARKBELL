// SPDX-License-Identifier: AGPL-3.0-only
import WatchLinkLab
import XCTest

@testable import WatchLink

final class EngineSurfaceTests: XCTestCase {
  func testRefusalExpiresAfterThreeSeconds() {
    var r = RefusalPresentation()
    XCTAssertNil(r.handle(.setGone, action: .miss, now: epoch))
    XCTAssertEqual(r.current(at: epoch.addingTimeInterval(2.99)), .setGone)
    XCTAssertNil(r.current(at: epoch.addingTimeInterval(3)))
    XCTAssertNil(
      r.handle(.alreadyLogged, action: .log(weight: 0, amount: 1), now: epoch.addingTimeInterval(4))
    )
    XCTAssertNil(r.current(at: epoch.addingTimeInterval(4)))
  }
  func testStalePreviewRequestsOneFreshPreview() {
    let p = FakeTrainingPort(snapshot: fixture(), today: WidgetState(updated: epoch))
    let bridge = PhoneBridge(port: p)
    var link = WristLink(device: UUID())
    var refusal = RefusalPresentation()
    link.receive(.snapshot(p.snapshot))
    func send(_ a: Action) -> Receipt {
      let c = link.enqueue(a, row: nil, at: epoch)!
      let reply = bridge.receive(.command(c), now: epoch)
      reply.forEach { link.receive($0) }
      guard case .receipt(let r) = reply[0] else { fatalError() }
      return r
    }
    _ = send(.preview(.finish))
    p.edit { $0.moves[0].rows[0].status = .logged }
    let a = Action.finish(.finish, confirmed: true)
    let r = send(a)
    guard case .rejected(let why) = r.outcome, let exit = refusal.handle(why, action: a, now: epoch)
    else { return XCTFail("no refresh") }
    XCTAssertNil(refusal.current(at: epoch))
    XCTAssertEqual(send(.preview(exit)).outcome, .accepted)
    let screen = FinishScreen(exit: exit, preview: link.snapshot?.preview, reachable: true)
    XCTAssertEqual(screen.preview?.counted, 1)
    XCTAssertEqual(link.decisions.count, 3)
  }
}
