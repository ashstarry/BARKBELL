// SPDX-License-Identifier: AGPL-3.0-only
import UIKit
import XCTest

@MainActor final class FixtureGalleryTests: XCTestCase {
  private struct Finding: Codable {
    let fixture, lang, size, type, element, description: String
  }
  private struct Capture: Codable {
    let fixture, lang, size, fingerprint: String
    let issues: [Finding]
  }
  nonisolated private func typeName(_ type: XCUIAccessibilityAuditType) -> String {
    switch type {
    case .contrast: return "contrast"
    case .elementDetection: return "elementDetection"
    case .hitRegion: return "hitRegion"
    case .sufficientElementDescription: return "sufficientElementDescription"
    case .dynamicType: return "dynamicType"
    case .textClipped: return "textClipped"
    case .trait: return "trait"
    default: return "audit-\(type.rawValue)"
    }
  }
  private func nonblank(_ shot: XCUIScreenshot) -> Bool {
    guard let image = shot.image.cgImage,
      let body = image.cropping(
        to: CGRect(
          x: 0, y: CGFloat(image.height) * 0.10, width: CGFloat(image.width),
          height: CGFloat(image.height) * 0.83)),
      let ctx = CGContext(
        data: nil, width: 64, height: 96, bitsPerComponent: 8, bytesPerRow: 256,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return false }
    ctx.draw(body, in: CGRect(x: 0, y: 0, width: 64, height: 96))
    let bytes = ctx.data!.assumingMemoryBound(to: UInt8.self)
    return (1..<64 * 96).contains { p in
      (0..<3).contains { abs(Int(bytes[p * 4 + $0]) - Int(bytes[$0])) > 12 }
    }
  }
  private func runGallery(_ lang: String, _ size: String) throws {
    executionTimeAllowance = 7200
    let list = try XCTUnwrap(
      Bundle(for: Self.self).url(forResource: "fixtures", withExtension: "txt"))
    let names = try String(contentsOf: list, encoding: .utf8).split(whereSeparator: \.isNewline)
      .map(String.init)
    let app = XCUIApplication()
    for fixture in names {
      try autoreleasepool {
        app.launchArguments = [
          "-shell-testing", "-training-fresh", "-ui-fixture", fixture, "-AppleLanguages",
          "(" + lang + ")", "-AppleLocale", lang == "es" ? "es_MX" : "en_US",
          "-UIPreferredContentSizeCategoryName",
          size == "default" ? "UICTContentSizeCategoryL" : "UICTContentSizeCategoryXL",
          "-ui-fixture-fx-time", "0.33",
        ]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 12), fixture)
        let root =
          fixture.hasPrefix("cards.") || fixture.hasPrefix("result.")
          ? "fixture.cards" : "fixture." + fixture
        _ = app.descendants(matching: .any).matching(identifier: root).firstMatch.waitForExistence(
          timeout: 2)
        RunLoop.current.run(until: Date().addingTimeInterval(0.9))
        var shot = XCUIScreen.main.screenshot()
        let deadline = Date().addingTimeInterval(8)
        while !nonblank(shot), app.state == .runningForeground, Date() < deadline {
          RunLoop.current.run(until:Date().addingTimeInterval(0.25))
          shot = XCUIScreen.main.screenshot()
        }
        XCTAssertTrue(nonblank(shot), fixture)
        let data = shot.pngRepresentation
        var hash: UInt64 = 14_695_981_039_346_656_037
        for i in stride(from: 0, to: data.count, by: max(1, data.count / 2048)) {
          hash = (hash ^ UInt64(data[i])) &* 1_099_511_628_211
        }
        let screenshot = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        screenshot.name = "\(lang)/\(size)/\(fixture)"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        var issues: [Finding] = []
        @MainActor func audit() throws {
          try app.performAccessibilityAudit { issue in
            let e = issue.element
            var element = ""
            if let e, e.exists { element = e.identifier.isEmpty ? e.label : e.identifier }
            issues.append(
              .init(
                fixture: fixture, lang: lang, size: size, type: self.typeName(issue.auditType),
                element: element,
                description: issue.detailedDescription.isEmpty
                  ? issue.compactDescription : issue.detailedDescription))
            return true
          }
        }
        do { try audit() } catch {
          do { try audit() } catch {
            issues.append(
              .init(
                fixture: fixture, lang: lang, size: size, type: "auditError", element: "",
                description: error.localizedDescription))
          }
        }
        let record = Capture(
          fixture: fixture, lang: lang, size: size, fingerprint: "\(data.count)-\(hash)",
          issues: issues)
        let metadata = XCTAttachment(
          data: try JSONEncoder().encode(record), uniformTypeIdentifier: "public.json")
        metadata.name = "gallery-record-\(lang)-\(size)-\(fixture).json"
        metadata.lifetime = .keepAlways
        add(metadata)
        print("GALLERY \(lang) \(size) \(fixture) issues=\(issues.count)")
        app.terminate()
      }
    }
  }
  func testEnglishDefault() throws { try runGallery("en", "default") }
  func testSpanishDefault() throws { try runGallery("es", "default") }
  func testEnglishLarge() throws { try runGallery("en", "large") }
  func testSpanishLarge() throws { try runGallery("es", "large") }
}
