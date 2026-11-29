// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftUI
import DesignSystem

/// Text follows the selected app language even when it differs from the phone.
struct TrainingCopy {
    let locale: Locale
    var spanish: Bool { locale.language.languageCode?.identifier == "es" }
    func text(_ key: String, _ values: String...) -> String {
        let path = Bundle.main.path(forResource: spanish ? "es" : "en", ofType: "lproj")
        let table = path.flatMap(Bundle.init(path:)) ?? .main
        let format = table.localizedString(forKey: key, value: key, table: nil)
        return values.isEmpty ? format : String(format: format, locale: locale, arguments: values)
    }
    func day(_ date: Date) -> String {
        date.formatted(.dateTime.locale(locale).weekday(.abbreviated))
    }
    func plan(_ name: String) -> String {
        switch name.lowercased() {
        case "rest", "rest day": return text("Rest day")
        case "full body", "full-body": return text("Full body")
        case "lower", "lower body": return text("Lower body")
        case "upper", "upper body": return text("Upper body")
        default:
            for (prefix, translation) in [("Full Body", text("Full body")), ("Upper", text("Upper body")), ("Lower", text("Lower body")), ("Push", text("Push")), ("Pull", text("Pull")), ("Legs", text("Legs"))] {
                if name.lowercased().hasPrefix(prefix.lowercased()) { return translation + String(name.dropFirst(prefix.count)) }
            }
            return name
        }
    }
}

enum SetupStep: String, Codable, CaseIterable {
    case opening, coach, pact, calibrate, focus, venue, skip, week
    /// The step's number in the first-run flow ("STEP 3 OF 5"); `SetupFlow.number(of:)` for either flow.
    var number: Int? { SetupFlow.firstRun.number(of: self) }
}

/// TASK-024 item 9: which pages the setup flow has, how they are counted and where "back" goes.
/// - `firstRun`: the splash, the coach, the tier and pact, then the plan steps (STEP 1–5 OF 5) and the week.
/// - `replan`: opened from inside the app (Plan › New, Settings › You / New plan, Home's "finish setup"): only the
///   plan steps (calibrate, focus, where you train: STEP 1–3 OF 3) and the week. Someone already in the app never
///   reaches the splash, the coach picker or the pact again; back on its first step closes the flow, nothing changed.
enum SetupFlow: Equatable {
    case firstRun, replan

    init(resuming: Bool) { self = resuming ? .replan : .firstRun }

    /// The numbered steps, in order. Calibrate comes before focus (founder, 2026-11-29): the focus page draws a body to
    /// poke, and it has to be the body the person just chose, never the default one.
    var steps: [SetupStep] {
        switch self {
        case .firstRun: [.coach, .pact, .calibrate, .focus, .venue]
        case .replan: [.calibrate, .focus, .venue]
        }
    }

    /// "STEP n OF total" for a numbered step, nil for the others (splash, skip, week).
    func number(of step: SetupStep) -> Int? { steps.firstIndex(of: step).map { $0 + 1 } }
    var total: Int { steps.count }

    /// Where the back key leads.
    enum Back: Equatable {
        /// To this step.
        case step(SetupStep)
        /// Close the flow (replan only), leaving the plan as it was.
        case close
        /// No back key here.
        case none
    }

    func back(from step: SetupStep) -> Back {
        switch self {
        case .firstRun:
            if step == .coach { return .step(.opening) }
        case .replan:
            if step == steps.first { return .close }
        }
        guard let i = steps.firstIndex(of: step), i > 0 else { return .none }
        return .step(steps[i - 1])
    }

    /// The page a flow opens on: first run at the splash; replan at the first plan step still to do after a skip
    /// (`remaining`: 1 = where you train, 2 = the focus step, otherwise calibrate).
    func entry(remaining: Int) -> SetupStep {
        switch self {
        case .firstRun: .opening
        case .replan: [1: .venue, 2: .focus][remaining] ?? .calibrate
        }
    }

    /// Whether a saved draft on `step` may be resumed in this flow (a replan never resumes onto the splash, the
    /// coach or the pact).
    func allows(_ step: SetupStep) -> Bool { self == .firstRun || steps.contains(step) || step == .week }
}

struct SetupDraft: Codable, Equatable {
    var setup = TrainingSetup()
    var step: SetupStep = .opening
    var resuming = false
    var profileID: UUID?
    static func load() throws -> SetupDraft? {
        let url = try draftURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
    func save() throws {
        try JSONEncoder().encode(self).write(to: Self.draftURL(), options: [.atomic, .completeFileProtection])
    }
    static func clear() throws {
        let url = try draftURL()
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    private static func draftURL() throws -> URL {
        // DECISION: calibration values in an unfinished draft are device-only, like the saved measurements.
        var dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("TrainingSetupDraft", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        return dir.appendingPathComponent("setup.json")
    }
}

struct SetupChip: View {
    var title: String
    var selected: Bool
    var multi = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(verbatim: title).font(BBFont.font(.body, size: 15)).multilineTextAlignment(.center)
                .padding(.horizontal, 5).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? BBColor.ink : BBColor.text)
                .background(selected ? (multi ? BBColor.lime : BBColor.yellow) : BBColor.card, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? BBColor.ink : BBColor.line, lineWidth: 2))
        }.buttonStyle(BBPressStyle()).bbKeySound(.choice).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SetupCTA: View {
    let title: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack { Text(verbatim: title.uppercased()).font(BBFont.font(.display, size: 21)); Spacer(); Image(systemName: "arrow.right").bold() }
                .foregroundStyle(BBColor.ink).padding(.horizontal, 15).frame(maxWidth: .infinity, minHeight: 50)
                .background(BBColor.lime, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(BBPressStyle()).bbKeySound(.big)
    }
}

/// Positions print across a half-length portrait’s lower silhouette. The actual
/// caption size determines when it needs the full width underneath the image.
struct TrainingOverprintLayout: Layout {
    enum Scene { case home, skip }
    let scene: Scene

    private struct Composition {
        let picture: CGRect
        let words: CGRect
        let height: CGFloat
    }

    private func compose(width: CGFloat, subviews: Subviews) -> Composition {
        let width = max(1, width)
        let isHome = scene == .home
        let pictureWidth = isHome ? min(149, width * 0.44) : width
        let pictureHeight = isHome ? pictureWidth : min(304, max(225, width * 0.82))
        let picture = CGRect(x: 0, y: 0, width: pictureWidth, height: pictureHeight)
        let left = isHome ? pictureWidth * 0.59 : width * 0.20
        let available = max(1, min(width - left - 5, isHome ? width : 238))
        let measured = subviews[1].sizeThatFits(ProposedViewSize(width: available, height: nil))
        // The face is in the upper part of every selected idle/smirk illustration.
        // Short copy can cross a shoulder or forearm. A taller translation takes
        // the wider lower edge instead of being squeezed into a narrow column.
        let fitsTorso = available >= 116 && measured.height <= pictureHeight * (isHome ? 0.91 : 0.46)
        if fitsTorso {
            let top = max(pictureHeight * (isHome ? 0.49 : 0.55),
                          pictureHeight * (isHome ? 0.80 : 0.77) - measured.height / 2)
            let words = CGRect(x: left, y: top, width: available, height: measured.height)
            return Composition(picture: picture, words: words, height: max(pictureHeight, words.maxY + 5))
        }
        let lowerWidth = max(1, width - 10)
        let lower = subviews[1].sizeThatFits(ProposedViewSize(width: lowerWidth, height: nil))
        let words = CGRect(x: 5, y: pictureHeight + 3, width: lowerWidth, height: lower.height)
        return Composition(picture: picture, words: words, height: words.maxY + 5)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 350
        guard subviews.count == 2 else { return .zero }
        return CGSize(width: width, height: compose(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let design = compose(width: bounds.width, subviews: subviews)
        for (index, frame) in [design.picture, design.words].enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                                  anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}
