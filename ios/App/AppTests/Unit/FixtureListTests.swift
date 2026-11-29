// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

@testable import BARKBELL

final class FixtureListTests: XCTestCase {
  @MainActor func testResetRemovesForcedGalleryDiary() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:dir) }
    let file = dir.appendingPathComponent("days.json")
    let defaults = try XCTUnwrap(UserDefaults(suiteName:UUID().uuidString))
    LowSleepDay(defaults:defaults,historyURL:file).force(.low(280))
    XCTAssertTrue(FileManager.default.fileExists(atPath:file.path))
    try LowSleepDay.resetGalleryDiary(at:file)
    XCTAssertFalse(FileManager.default.fileExists(atPath:file.path))
    XCTAssertNil(LowSleepDay(defaults:defaults,historyURL:file).assessment)
  }
  @MainActor func testCanonicalFixtureListMatchesAppInBothDirections() throws {
    let file = try XCTUnwrap(
      Bundle(for: Self.self).url(forResource: "fixtures", withExtension: "txt"))
    let listed = try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline)
      .map(String.init)
    let excludedPath = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("tools/gallery/excluded.txt")
    let excluded = try String(contentsOf: excludedPath, encoding: .utf8).split(whereSeparator: \.isNewline).map { row in
      let fields = row.split(separator: "\t", maxSplits: 1)
      XCTAssertEqual(fields.count, 2)
      return String(fields[0])
    }
    XCTAssertEqual(excluded, RestActivityFixture.State.allCases.map { "rest." + $0.rawValue }.sorted())
    XCTAssertTrue(Set(listed).isDisjoint(with: excluded))
    var names = LoggerFixture.State.allCases.map { "logger." + $0.rawValue }
    names += OnboardingFixture.State.allCases.map { "onboarding." + $0.rawValue }
    names += HomeFixture.State.allCases.map { "home." + $0.rawValue }
    names += CoachFixture.State.allCases.map { "coach." + $0.rawValue }
    // The card router has associated-value cases. Extract its actual route literals, then
    // ask its initializer to validate them (extra suffixes are aliases, not separate states).
    let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    names += CardioFixture.State.allCases.map { "cardio." + $0.rawValue }
    names += DetailFixture.State.allCases.map { "detail." + $0.rawValue }
    names += SwapFixture.State.allCases.map { "swap." + $0.rawValue }
    names += PlanFixture.State.allCases.map { "plan." + $0.rawValue }
    names += LogFixture.State.allCases.map { "log." + $0.rawValue }
    names += LogDetailFixture.State.allCases.map { "log." + $0.rawValue }
    names += PacksFixture.State.allCases.map { "packs." + $0.rawValue }
    names += ImportFixture.State.allCases.map { "import." + $0.rawValue }
    names += CourtesyFixture.State.allCases.map { "courtesy." + $0.rawValue }
    names += AdminChatterFixture.State.allCases.map { "admin." + $0.rawValue }
    for state in CourtesyFixture.State.allCases { XCTAssertNotNil(CourtesyFixture.view(state.rawValue), state.rawValue) }
    let bodySource = try String(contentsOf: app.appendingPathComponent("Features/Body/BodyFixtures.swift"), encoding: .utf8)
    func literals(_ pattern: String, in source: String) throws -> Set<String> {
      let regex = try NSRegularExpression(pattern:pattern)
      return Set(regex.matches(in:source,range:NSRange(source.startIndex...,in:source)).compactMap {
        Range($0.range(at:1),in:source).map { String(source[$0]) }
      })
    }
    // Settings states live in their own file and are routed through BodyGroupFixture.
    names += SettingsFixtures.states.map { "settings." + $0 }
    for state in SettingsFixtures.states {
      XCTAssertNotNil(BodyGroupFixture.view(arguments:["-ui-fixture","settings."+state]),state)
    }
    let bodyGroups = try literals(#"case \("(\w+)","#, in:bodySource)
    let words = try literals(#""([a-zA-Z0-9_-]+)""#,in:bodySource).union(BodyModel.Mood.allCases.map(\.rawValue))
    for g in bodyGroups {
      for word in words {
        let key = g+"."+word
        if BodyGroupFixture.view(arguments:["-ui-fixture",key]) != nil { names.append(key) }
      }
    }
    let source = try String(
      contentsOf: app.appendingPathComponent("Features/Cards/CardsFixtures.swift"), encoding: .utf8)
    let parser = try XCTUnwrap(
      source.components(separatedBy: "switch parts.first {").dropFirst().first)
    let literal = try NSRegularExpression(pattern: #"case "([^"]+)":"#)
    var group = ""
    for line in parser.components(separatedBy: .newlines) {
      if line.contains("default: return nil") && group.isEmpty { break }
      guard let match = literal.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
        let range = Range(match.range(at: 1), in: line)
      else {
        if line.contains("default: return nil") { group = "" }
        continue
      }
      let word = String(line[range])
      if group.isEmpty {
        group = word
        continue
      }
      let key = group + "." + word
      if line.contains("Level.init") {
        names += CardsFixture.Level.allCases.map { key + "." + $0.rawValue }
      } else {
        names.append(key)
      }
    }
    for key in names where key.hasPrefix("cards.") || key.hasPrefix("result.") {
      XCTAssertNotNil(CardsFixture.State(key), key)
    }
    // Also guard the route discovery itself: a newly wired fixture group or a new
    // launch-argument dispatcher must not disappear just because both lists omit it.
    let knownDispatchers = Set(["FixtureRouter.swift", "HomeFixtures.swift", "BodyFixtures.swift", "PlanFixtures.swift", "CardioFixtures.swift"])
    let swiftFiles = try XCTUnwrap(
      FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
    var dispatchers = Set<String>()
    var routedGroups = Set<String>()
    let prefix = try NSRegularExpression(pattern: #"(?:hasPrefix|state)\("([a-zA-Z0-9_-]+)\."(?:\)|,)"#)
    for case let file as URL in swiftFiles where file.pathExtension == "swift" {
      if file.pathComponents.contains("AppTests") || file.pathComponents.contains("ShellTests") {
        continue
      }
      let body = try String(contentsOf: file, encoding: .utf8)
      // The fresh-fixture isolation helper reads the flag without dispatching any screens.
      if file.lastPathComponent == "GalleryIsolation.swift" && file.pathComponents.contains("Services") { continue }
      guard body.contains(#""-ui-fixture""#) else { continue }
      dispatchers.insert(file.lastPathComponent)
      for match in prefix.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
        if let range = Range(match.range(at: 1), in: body) {
          routedGroups.insert(String(body[range]))
        }
      }
    }
    XCTAssertEqual(
      dispatchers, knownDispatchers, "Extend the registry comparison for new launch dispatchers")
    let registeredGroups = Set(
      (listed + excluded).compactMap { $0.split(separator: ".").first.map(String.init) })
    XCTAssertTrue(
      routedGroups.isSubset(of: registeredGroups),
      "Missing fixture groups: \(routedGroups.subtracting(registeredGroups))")
    XCTAssertEqual(listed, Array(Set(names)).sorted())
    for key in listed + excluded {
      let args = ["-ui-fixture", key]
      switch key.split(separator: ".").first {
      case "plan","log","rest","import": XCTAssertNotNil(PlanFixture.view(arguments:args),key)
      case "cardio","detail","swap": XCTAssertNotNil(GroupAFixture.view(arguments:args),key)
      case "home","coach": XCTAssertNotNil(HomeFixture.view(arguments:args),key)
      default: break
      }
    }
  }
}
