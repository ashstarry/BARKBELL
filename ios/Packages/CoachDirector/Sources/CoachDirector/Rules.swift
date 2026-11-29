// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Increasing authority for simultaneous opportunities and replacements.
public enum Priority: Int, Codable, Sendable {
    case chatter, preSet, progress, fact, care
}

extension Tier {
    /// The tier's order (content sharing and the tone; TASK-035: never how much is said).
    var rank: Int { self == .chill ? 0 : self == .drill ? 1 : 2 }
}

extension Scenario {
    var priority: Priority {
        switch self {
        case .unwell, .failure, .shield, .lowSleep, .lowSleepRest, .lowSleepPush, .saved, .dayOff, .outdoor, .widgetShield, .widgetRest, .widgetUnwell: return .care
        case .half, .lastTwo: return .progress
        case .cry, .exercise, .warmup: return .preSet
        case .ambient, .hype, .cue: return .chatter
        default: return .fact
        }
    }

    /// Required presentation route at the listener's current intensity.
    public func form(for tier: Tier) -> Form {
        switch self {
        case .over30, .over120, .over240: return tier == .chill ? .banner : .interrupt
        case .record, .lowSleep, .lowSleepPush, .failure, .unwell, .shield, .saved, .cry, .abandon: return .interrupt
        case .ambient, .exercise, .hype, .cue: return .banterBox
        case .notifyEarly, .notifyLate, .notifyLast, .forgotten, .backgroundOver: return .notification
        case .widgetMorning, .widgetAfternoon, .widgetEvening, .widgetDone, .widgetRest, .widgetShield, .widgetUnwell, .widgetIdle: return .widget
        case .liveRest, .liveOver: return .liveActivity
        default: return .banner
        }
    }

    var isOvertimeStage: Bool { [.over30,.over120,.over240].contains(self) }

    var variables: Set<String> {
        switch self {
        case .record, .reduced, .shortSet, .onTime, .failure: return ["exercise", "weight", "reps"]
        case .exercise, .swapped: return ["exercise"]
        case .over30, .over120, .over240, .liveOver, .backgroundOver: return ["overtime"]
        case .streak, .returning, .widgetIdle, .notifyEarly, .notifyLate, .notifyLast: return ["days"]
        case .lowSleep: return ["sleep"]
        case .liveRest: return ["seconds"]
        default: return []
        }
    }

    var target: Int {
        switch self {
        case .cry: return 24
        case .ambient: return 32
        // TASK-033: 16 hype lines per coach and tier; 40 cues per coach (8 families × 5), shared by every tier.
        case .hype: return 16
        case .cue: return 40
        case .onTime: return 8
        case .start, .dawn, .lunch, .rush, .night, .weekday, .lowSleep, .rested,
             .half, .lastTwo, .over30, .over120, .over240: return 4
        case .record, .finish, .pack: return 6
        default: return 1
        }
    }
}

extension Form {
    // DECISION: word budgets per locale, including the resolved value of every token.
    var limit: Int {
        switch self {
        case .interrupt: return 10
        case .banner: return 18
        case .banterBox: return 36
        case .notification: return 18
        case .widget: return 8
        case .liveActivity: return 6
        }
    }
}

extension String {
    var wordCount: Int { split(whereSeparator: \.isWhitespace).count }
    /// Every line of every pack is checked when the packs load (at launch, on the main thread): each pattern is
    /// compiled once and kept, not once per call (3,600 lines × 12 patterns took seconds).
    func matches(_ pattern: String) -> Bool {
        guard let regex = CompiledPatterns.shared.regex(pattern) else { return false }
        return regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)) != nil
    }
    /// `self` with every match of `pattern` removed.
    func removing(_ pattern: String) -> String {
        guard let regex = CompiledPatterns.shared.regex(pattern) else { return self }
        return regex.stringByReplacingMatches(in: self, range: NSRange(startIndex..., in: self), withTemplate: "")
    }
    var tokens: [String] {
        components(separatedBy: "{").dropFirst().compactMap { $0.split(separator: "}", maxSplits: 1).first.map(String.init) }
    }
}

/// Compiled regular expressions by pattern (a pattern that does not compile matches nothing, as before).
final class CompiledPatterns: @unchecked Sendable {
    static let shared = CompiledPatterns()
    private var cache: [String: NSRegularExpression?] = [:]
    private let lock = NSLock()
    func regex(_ pattern: String) -> NSRegularExpression? {
        lock.lock(); defer { lock.unlock() }
        if let known = cache[pattern] { return known }
        let compiled = try? NSRegularExpression(pattern: pattern)
        cache[pattern] = compiled
        return compiled
    }
}

/// An actionable diagnostic. Affected copy is excluded from the indicated route.
public struct Finding: Hashable, CustomStringConvertible, Sendable {
    public let id, rule, detail: String
    public var description: String { "\(id)\t\(rule)\t\(detail)" }
}

/// Offline editorial checks. Human bilingual claim and tone review is also required.
public enum CoachLint {
    static let banned = #"(?i)(?:\b17\+|\b(?:adult|adulto|uncensored|sin censura|opengym|app store review|graffiti calendar|tarkov|balatro|tft|fuck\w*|shit\w*|motherfuck\w*|bullshit|assholes?|cunts?|bitch(?:es)?|nigg(?:er|a)s?|kikes?|spics?|puta[s]?|puto[s]?|mierda|pendej\w*|cabr[oó]n(?:es)?|ching(?:ada|ado|ar)|cojones|retard(?:ed|s)?|faggots?|maric[oó]n(?:es)?|revisi[oó]n de (?:la )?app store|calendario de grafiti)\b)"#
    static let observation = #"(?i)(?:\b(?:you(?:’re|'re| are| were| just)? (?:scroll(?:ed|ing)?|texting|checking your phone|hung on|held the rails|half.repp\w*)|phone.scrollers just like you|saw you|your hands are shaking|your right shoelace|your ankle stability looked|your inter-set heart-rate|tu[s]? manos tiemblan|te vi|est[aá]s (?:mirando (?:tu|el) (?:celular|m[oó]vil)|colg[aá]ndote|texteando|revisando (?:tu|el) celular)))"#
    static let ridicule = #"(?i)\b(?:fatso|cripple|weak for a (?:girl|woman)|gord[oa] asqueros[oa]|lisiad[oa])\b"#
    /// Lint raw JSON, including structural problems such as missing Spanish.
    public static func check(data: Data) -> [Finding] {
        do { return check(try LinePack.load(data)) }
        catch { return [Finding(id: "$", rule: "schema", detail: error.localizedDescription)] }
    }
    /// Audit every language, variant and allowed presentation in source order.
    public static func check(_ pack: LinePack) -> [Finding] { pack.lines.flatMap(check) }

    static func check(_ line: CoachLine) -> [Finding] {
        var findings: [Finding] = []
        func report(_ code: String, _ detail: String) {
            findings.append(Finding(id: line.id, rule: code, detail: detail))
        }
        if !line.tags.contains(.reviewed) || line.tags.contains(.needsReview) {
            report("review", "Bilingual claim and tone review pending")
        }
        let requirements: [Tag: Set<Scenario>] = [
            .claimPR: [.record], .claimOvertime: [.over30,.over120,.over240,.backgroundOver,.liveOver],
            .claimLowSleep: [.lowSleep,.lowSleepRest,.lowSleepPush], .claimFailure: [.failure], .claimStreak: [.streak],
            .claimReduced: [.reduced], .claimGold: [.gold], .claimOnTime: [.onTime]
        ]
        if [.cry,.exercise,.hype,.cue].contains(line.scenario) && line.register == .fact {
            report("unsupported-claim", "Pre-set cues cannot accuse the user of observed form")
        }
        for tag in line.tags where ![.reviewed,.shareDown,.needsReview].contains(tag) {
            if let allowed = requirements[tag] {
                if !allowed.contains(line.scenario) { report("unsupported-claim", tag.rawValue) }
            } else { report("red-line-tag", tag.rawValue) }
        }
        let measuredSleep = line.scenario == .lowSleep && line.register == .data && line.text.en.neutral.contains("{sleep}")
        if line.scenario.priority == .care && line.register != .care && !measuredSleep {
            report("register", "Care trigger requires care copy")
        }
        if !line.forms.contains(where: { form in Tier.allCases.contains { tier in
            (tier == line.tier || (line.tags.contains(.shareDown) && tier.rank > line.tier.rank)) && form == line.scenario.form(for: tier)
        } }) { report("route", "No matching delivery form") }
        if (line.exercise != nil || line.group != nil) && line.scenario != .exercise {
            report("selector", "Exercise targeting requires exercise scenario")
        }
        if line.scenario.isOvertimeStage && ![.fact,.data].contains(line.register) {
            report("register", "Overtime reports elapsed rest only")
        }
        for address in Address.allCases {
            if line.text.en.resolve(address).tokens.sorted() != line.text.es.resolve(address).tokens.sorted() {
                report("token-mismatch", address.rawValue)
            }
        }
        for lang in Language.allCases {
            for script in line.text[lang].all {
                let location = lang.rawValue
                if line.scenario != .record && script.matches(#"(?i)\b(?:you (?:just )?(?:hit|set|broke) (?:a |your )(?:new |personal )?(?:pr|record)|nuevo récord personal)\b"#) {
                    report("unsupported-claim", "\(location) needs a confirmed record")
                }
                if lang == .es && line.text.es.neutral == script && script.matches(#"(?i)\b(?:muchacho|campeón|soldado|bienvenido|lista para ti|listo para ti)\b"#) {
                    report("gendered-neutral", location)
                }
                if line.scenario.isOvertimeStage && line.tier == .drill && script.wordCount > 6 {
                    report("length", "\(location) Drill overtime \(script.wordCount)/6")
                }
                if script.matches(banned) { report("banned", location) }
                if script.matches(ridicule) { report("protected-target", location) }
                let accusation = #"(?i)\b(?:you (?:were |are |keep |just |kept )?(?:checking|scrolling|swiping|texting|filming|half.repping)|(?:stop|quit) (?:scrolling|swiping|texting|fixing your hair)|put (?:that|your) phone (?:down|away)|deja de (?:textear|mirar (?:tu|el) celular)|suelta (?:ese|el) celular|you.{0,15}hanging (?:on|onto) the (?:rails|handles))\b"#
                let surveillance = #"(?i)\b(?:phone|cellphone|tiktok|scrolling|swiping|celular|móvil|texteando|half.rep(?:s)?|half.squat(?:s)?|medias sentadillas|handrails?|pasamanos)\b"#
                let allegesSurveillance = [.fact,.data].contains(line.register) && script.matches(surveillance)
                if script.matches(observation) || script.matches(accusation) || allegesSurveillance {
                    report("unsupported-claim", location)
                }
                if script.matches(#"(?i)\b(?:push through (?:the )?pain|entrena (?:a pesar del|con) dolor)\b"#) {
                    report("unsafe-pressure", location)
                }
                if script.matches(#"\p{Unified_Ideograph}"#) { report("language", location) }
                if lang == .es && script.matches(#"(?i)\b(vosotros|vosotras|vos|boludo|hostia|gilipollas)\b"#) {
                    report("dialect", location)
                }
                if line.coach == .mack && script.matches(#"(?i)\b(soldier|soldado)\b"#) { report("address", location) }
                let remainder = script.removing(#"\{[a-z]+\}"#)
                if remainder.contains("{") || remainder.contains("}") || !Set(script.tokens).isSubset(of: line.scenario.variables) {
                    report("placeholder", location)
                }
                for form in line.forms where script.wordCount > form.limit {
                    report("length", "\(location) \(form.rawValue) \(script.wordCount)/\(form.limit)")
                }
                // DECISION: 2.5 spoken words per second until measured audio is available.
                let seconds = line.audioSeconds ?? Double(script.wordCount) / 2.5
                if line.audioSeconds == nil && seconds > (line.scenario == .cry ? 2.5 : 8) { report("text-only", location) }
            }
        }
        return findings
    }
}

extension CoachLine {
    func available(at intensity: Tier) -> Bool {
        tier == intensity || (tags.contains(.shareDown) && tier.rank < intensity.rank)
    }
    var isPlayable: Bool {
        tags.contains(.reviewed) && !tags.contains(.needsReview) && !CoachLint.check(self).contains { !["text-only","length"].contains($0.rule) }
    }
    func fits(_ form: Form, at listenerTier: Tier) -> Bool {
        let limit = scenario.isOvertimeStage && listenerTier == .drill ? 6 : form.limit
        return forms.contains(form) && (text.en.all + text.es.all).allSatisfy { $0.wordCount <= limit }
    }
}

/// A coach/tier opportunity with its usable distinct bilingual script count and target.
public struct CoverageCell: Sendable {
    public let coach: Coach
    public let tier: Tier
    public let scenario: Scenario
    public let selector: String?
    public let count, target: Int
}

/// Full matrix, including empty cells and the exercise/group expansion targets.
public enum Coverage {
    public static let signatureExercises = "back_squat bulgarian_split_squat hip_thrust deadlift leg_extension leg_curl bench_press incline_press chest_press shoulder_press lateral_raise chest_fly lat_pulldown pull_up cable_row biceps_curl cable_accessory core incline_walk stairs rower bike treadmill_sprint tabata".split(separator: " ").map(String.init)

    /// Filter the returned cells by count < target for the production writing backlog.
    public static func cells(_ pack: LinePack) -> [CoverageCell] {
        let pools = pack.playableByScenario
        var result: [CoverageCell] = []
        for coach in Coach.allCases {
            for tier in Tier.allCases {
                for scenario in Scenario.allCases {
                    let rows = pools[scenario, default: []].filter { $0.coach == coach && $0.available(at: tier) && $0.fits(scenario.form(for: tier), at: tier) }
                    func add(_ rows: [CoachLine], _ key: String?, _ target: Int) {
                        let count = min(Set(rows.map(\.text.en.neutral)).count, Set(rows.map(\.text.es.neutral)).count)
                        result.append(.init(coach: coach, tier: tier, scenario: scenario, selector: key, count: count, target: target))
                    }
                    add(rows, nil, scenario.target)
                    if scenario == .exercise {
                        for key in signatureExercises { add(rows.filter { $0.exercise == key }, key, 3) }
                        for group in ExerciseGroup.allCases { add(rows.filter { $0.group == group }, group.rawValue, 6) }
                    }
                }
            }
        }
        return result
    }
}
