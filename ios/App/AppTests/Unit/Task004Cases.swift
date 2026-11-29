// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import BARKBELL

enum Task004Cases {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()
    static func rows<T: Decodable>(_ section: String, _: T.Type) throws -> [T] {
        let url = try XCTUnwrap(Bundle(for: SleepTimingTests.self).url(forResource:"task004_cases", withExtension:"json"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String:Any])
        XCTAssertEqual(root["zone"] as? String,calendar.timeZone.identifier)
        return try JSONDecoder().decode([T].self, from: JSONSerialization.data(withJSONObject: XCTUnwrap(root[section])))
    }
    static func date(_ value: String) -> Date {
        let n = value.split { !$0.isNumber }.compactMap { Int($0) }
        return calendar.date(from:DateComponents(year:n[0],month:n[1],day:n[2],hour:n.count > 3 ? n[3] : 0,minute:n.count > 4 ? n[4] : 0))!
    }
}
final class SleepTimingTests: XCTestCase {
    struct Row: Decodable { let time: String, existing: String?, evaluate: Bool }
    func testReference() throws {
        for r in try Task004Cases.rows("sleepTiming",Row.self) {
            let n = r.time.split(separator:":").compactMap { Int($0) }
            let decision: SleepDecision? = try r.existing.map { try XCTUnwrap(["noData":SleepDecision.noData,"ok":.ok(400),"low":.low(330)][$0]) }
            XCTAssertEqual(shouldEvaluate(minuteOfDay:n[0]*60+n[1],existing:decision),r.evaluate,r.time)
        }
    }
}
