// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
import BarkbellData
@testable import BARKBELL

final class NumberFormatTests: XCTestCase {
    func testExamples() {
        for id in ["en_US", "es_MX"] {
            let locale = Locale(identifier: id)
            for (value, expected) in [(8520.0,"8,520"),(79236,"79,236"),(2720,"2,720"),(3.1,"3.1"),(44.5,"44.5"),(45,"45"),(1234.56,"1,234.6")] {
                XCTAssertEqual(WorkoutCopy.number(value, locale), expected)
            }
            XCTAssertEqual(TrainingNumber.decimalKey, ".")
        }
    }
    func testRegion() {
        for (id, weight, speed, distance) in [("en_US","lb","mph","mi"),("es_US","lb","mph","mi"),("es_MX","kg","km/h","km"),("en_GB","kg","km/h","km"),("es_ES","kg","km/h","km")] {
            let unit = UserProfile.defaultWeightUnit(region: Locale(identifier: id))
            XCTAssertEqual(unit, weight)
            XCTAssertEqual(UserProfile.speed(forWeightUnit: unit), speed)
            XCTAssertEqual(UserProfile.distance(forWeightUnit: unit), distance)
        }
    }
}
