// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
@testable import BARKBELL

final class RestCaptionTests: XCTestCase {
    func testSplit() {
        for (text,before,token,after) in [("Rest's over. {overtime} gone.","Rest's over. ","overtime"," gone."),("Next set.","Next set.","","")] {
            let parts = BarkbellRestAttributes.Caption(text)
            XCTAssertEqual(parts.before,before)
            XCTAssertEqual(parts.token,token)
            XCTAssertEqual(parts.after,after)
        }
    }
}
