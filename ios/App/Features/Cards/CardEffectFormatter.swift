// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import Foundation

/// Prints the same condition tree and operands that CardEngine evaluates at settlement.
struct CardEffectFormatter {
    let locale: Locale

    var language: String { locale.language.languageCode?.identifier == "es" ? "es" : "en" }

    func localized(_ text: CardText) -> String { language == "es" ? text.es : text.en }

    func text(_ key: String, _ arguments: String...) -> String {
        let bundle = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        let format = bundle.localizedString(forKey: key, value: key, table: nil)
        return arguments.isEmpty ? format : String(format: format, locale: locale, arguments: arguments)
    }

    func number(_ value: Double) -> String {
        TrainingNumber.format(value, decimals: 2)
    }

    func chip(for effect: Effect) -> String {
        let amount = number(effect.amount)
        switch effect.kind {
        case .flat: return "+" + amount
        case .add: return "+" + amount + "×"
        case .times: return "×" + amount
        case .baseFraction, .cardioFraction: return "+" + number(100 * effect.amount) + "%"
        case .upgradePack: return text("PACK ↑")
        case .extraPack:
            return effect.amount >= 1 ? text("+1 PACK") : text("%@%% PACK", number(effect.amount * 100))
        }
    }

    func description(of effect: Effect) -> String {
        let amount = number(effect.amount)
        let reward: String
        switch effect.kind {
        case .flat: reward = text("Gain %@ points", amount)
        case .add: reward = text("Add %@ to your multiplier", amount)
        case .times: reward = text("Multiply your score by %@", amount)
        case .baseFraction: reward = text("Gain %@%% of your base score", number(effect.amount * 100))
        case .cardioFraction: reward = text("Gain %@%% of your cardio points", number(effect.amount * 100))
        case .upgradePack: reward = text("Upgrade one pack")
        case .extraPack:
            reward = effect.amount >= 1 ? text("Earn an extra pack") : text("Get a %@%% chance at an extra pack", number(effect.amount * 100))
        }
        var payoff = reward
        if let unit = effect.perUnits {
            payoff += " " + frequency(effect.condition.metric, units: unit)
        }
        if let cap = effect.maxStacks { payoff += " " + text("(up to %@ times)", number(Double(cap))) }
        return [condition(effect.condition), payoff].filter { !$0.isEmpty }.joined(separator: ". ") + "."
    }

    private func frequency(_ metric: Metric, units: Double) -> String {
        let name: String
        switch metric {
        case .fact(kind: .volumeSteps): return text("per 5% above your usual volume")
        case .fact(kind: .punctual): return text("per on-time set")
        case .fact(kind: .streakDays): return text("for every %@ streak days", number(units))
        case .distinctExercises:
            if units == 1 { return text("per qualifying exercise") }
            name = text("qualifying exercises")
        case .cardioMinutes, .continuousCardioMinutes: name = text("qualifying minutes")
        default: return units == 1 ? text("per qualifying set") : text("for every %@ qualifying sets", number(units))
        }
        return text("for every %@ %@", number(units), name)
    }

    func condition(_ condition: Condition) -> String {
        var clauses = [requirement(condition)]
        if let all = condition.all { clauses.append(contentsOf: all.map(self.condition)) }
        if let any = condition.any, !any.isEmpty {
            let options = any.map(self.condition)
            clauses.append(text("Meet any one of these: %@", options.joined(separator: " / ")))
        }
        return clauses.filter { !$0.isEmpty }.joined(separator: ". ")
    }

    private func requirement(_ c: Condition) -> String {
        switch c.metric {
        case .fact(let fact): return factText(fact, c)
        case .sets(let filter), .distinctExercises(let filter), .trailingWorkSets(let filter):
            let singular = c.minimum == 1 && c.maximum == nil
            let count = bounds(c)
            var trailing = false
            let base: String
            switch c.metric {
            case .distinctExercises:
                let noun = singular ? text("different exercise") : text("different exercises")
                base = text("Complete %@ %@", count, noun)
            case .trailingWorkSets:
                trailing = true
                base = text("Finish with %@ consecutive planned sets", count)
            default:
                let noun: String
                if filter.includeWarmups == true {
                    noun = singular ? text("set") : text("sets")
                } else {
                    noun = singular ? text("working set") : text("working sets")
                }
                base = text("Complete %@ %@", count, noun)
            }
            return base + setDetails(filter, trailing: trailing)
        case .cardioMinutes(let alternatives), .continuousCardioMinutes(let alternatives):
            let interval: String
            if case .continuousCardioMinutes = c.metric { interval = text("continuous cardio minutes") }
            else { interval = text("cardio minutes") }
            let first = c.minimum == 0 && c.strictMinimum == true && c.maximum == nil
                ? text("Log some cardio") : text("Log %@ %@", bounds(c), interval)
            let choices = alternatives.map(segmentDetails).filter { !$0.isEmpty }
            return ([first] + (choices.isEmpty ? [] : [alternativesText(choices)])).joined(separator: " · ")
        }
    }

    private func bounds(_ c: Condition, format: ((Double) -> String)? = nil) -> String {
        let render = format ?? number
        if let max = c.maximum {
            if max == c.minimum { return render(max) }
            if c.minimum == 0 && c.strictMinimum != true { return text("up to %@", render(max)) }
            if c.strictMinimum == true { return text("over %@ and up to %@", render(c.minimum), render(max)) }
            return text("%@–%@", render(c.minimum), render(max))
        }
        return c.strictMinimum == true ? text("over %@", render(c.minimum)) : text("at least %@", render(c.minimum))
    }

    private func time(_ value: Double) -> String {
        let n = Int(value)
        return String(format: "%02d:%02d", n / 60, n % 60)
    }

    private func factText(_ fact: WorkoutFact, _ c: Condition) -> String {
        switch fact {
        case .always: return ""
        case .full: return text("Finish the entire workout")
        case .allPlannedSets: return text("Finish every planned set")
        case .streakDays: return text("Keep a streak of %@ days", bounds(c))
        case .punctual: return text("Start %@ sets within 15 seconds after the rest timer ends", bounds(c))
        case .zeroOvertime: return text("Keep every recorded rest within the 15-second grace period")
        case .firstThreeClean: return text("Keep the first three working sets within the rest timer’s grace period")
        case .volumeSteps: return text("Beat your four-week volume average by at least %@%%", number(c.minimum * 5))
        case .upperAboveAverage: return text("Beat your four-week upper-body volume average")
        case .startMinute, .endMinute:
            let window: String
            if let end = c.maximum { window = text("between %@ and %@", time(c.minimum), time(end)) }
            else { window = text("at %@ or later", time(c.minimum)) }
            return fact == .startMinute ? text("Start %@", window) : text("Finish %@", window)
        case .endWeekday:
            var cal = Calendar(identifier: .gregorian)
            cal.locale = locale
            let days = cal.weekdaySymbols.enumerated().compactMap { i, day -> String? in
                let n = Double(i + 1)
                return (c.strictMinimum == true ? n > c.minimum : n >= c.minimum) && n <= (c.maximum ?? 7) ? day : nil
            }
            return text("Finish on %@", alternativesText(days))
        case .durationPercent: return text("Use %@%% of the planned time", bounds(c))
        case .warmThenTarget: return text("After two warm-up sets, hit a planned target, progression target or PR")
        case .sleepHours: return text("Sleep %@ hours before training", bounds(c))
        case .firstWorkoutAfterShieldDays: return text("Return for your first workout after %@ shield days", bounds(c))
        case .daysSinceShieldBonus: return text("Leave %@ days between shield bonuses", bounds(c))
        case .usedSubstitute: return text("Use an exercise substitution")
        case .outdoorSyncThisWeek: return text("Sync an outdoor workout this week")
        case .strengthCompletedThisWeek: return text("Complete a strength workout this week")
        case .perfectWeekEnd: return text("Finish the last planned session of a perfect week")
        case .sharedPlan: return text("Share a plan this month")
        case .traded: return text("Trade a card this month")
        case .posted: return text("Share a card poster this month")
        case .note: return text("Include an exercise with a pinned note in the plan")
        case .headphones: return text("Keep headphone coaching on throughout the workout")
        }
    }

    private func alternativesText(_ parts: [String]) -> String {
        parts.formatted(.list(type: .or).locale(locale))
    }

    private func setDetails(_ f: SetFilter, trailing: Bool) -> String {
        var qualifiers = [String]()
        if let m = f.movements { qualifiers.append(text("of %@", alternativesText(m.map(movement)))) }
        if let r = f.region { qualifiers.append(text("for %@", region(r))) }
        if let e = f.equipment { qualifiers.append(text("using %@", alternativesText(e.map(equipment)))) }
        var parts = [String]()
        func flag(_ value: Bool?, _ label: String) {
            guard let value else { return }
            parts.append(value ? label : text("excluding %@", label))
        }
        if !trailing { flag(f.planned, text("planned sets")) }
        flag(f.heavy, text("heavy loads"))
        flag(f.superset, text("supersets"))
        flag(f.dropSet, text("drop sets"))
        flag(f.personalRecord, text("personal records"))
        flag(f.minimumIncrease, text("the smallest weight increase"))
        flag(f.progressionReady, text("ready to increase the weight"))
        if let lo = f.minimumReps, let hi = f.maximumReps { parts.append(text("%@–%@ reps", number(Double(lo)), number(Double(hi)))) }
        else if let lo = f.minimumReps { parts.append(text("at least %@ reps", number(Double(lo)))) }
        else if let hi = f.maximumReps { parts.append(text("up to %@ reps", number(Double(hi)))) }
        if f.includeWarmups == true { parts.append(text("warm-ups count")) }
        let afterNoun = qualifiers.isEmpty ? "" : " " + qualifiers.joined(separator: " ")
        let restrictions = parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")"
        return afterNoun + restrictions
    }

    private func segmentDetails(_ f: SegmentFilter) -> String {
        var parts = [String]()
        if let kinds = f.kinds { parts.append(alternativesText(kinds.map(cardio))) }
        if let incline = f.minimumIncline { parts.append(text("incline of %@%% or higher", number(incline))) }
        if f.uphill == true { parts.append(text("uphill")) }
        if let lo = f.minimumBPM, let hi = f.maximumBPM { parts.append(text("heart rate %@–%@ bpm", number(lo), number(hi))) }
        else if let lo = f.minimumBPM { parts.append(text("heart rate at least %@ bpm", number(lo))) }
        else if let hi = f.maximumBPM { parts.append(text("heart rate up to %@ bpm", number(hi))) }
        if let intervals = f.intervals { parts.append(intervals ? text("intervals") : text("steady cardio")) }
        if let fast = f.fast { parts.append(fast ? text("fast cardio") : text("easy cardio")) }
        return parts.joined(separator: ", ")
    }

    func region(_ value: Region) -> String {
        switch value {
        case .upper: return text("upper body")
        case .lower: return text("lower body")
        case .core: return text("core")
        case .other: return text("other regions")
        }
    }

    func equipment(_ value: Equipment) -> String {
        switch value {
        case .barbell: return text("barbell")
        case .dumbbell: return text("dumbbells")
        case .cable: return text("cables")
        case .fixedMachine: return text("weight machines")
        case .bodyweight: return text("body weight")
        case .other: return text("other equipment")
        }
    }

    func movement(_ value: Movement) -> String {
        switch value {
        case .squat: return text("squats")
        case .hipThrust: return text("hip thrusts")
        case .deadlift: return text("deadlifts")
        case .benchOrChestPress: return text("bench or chest presses")
        case .backRowPulldownPullup: return text("rows, pulldowns or pull-ups")
        case .splitSquatOrLunge: return text("split squats or lunges")
        case .shoulderPressOrLateralRaise: return text("shoulder presses or lateral raises")
        case .curlOrPushdown: return text("curls or pushdowns")
        case .pullupDipPushup: return text("pull-ups, dips or push-ups")
        case .pulling: return text("pulling movements")
        case .facePullOrReverseFly: return text("face pulls or reverse flyes")
        case .calfRaise: return text("calf raises")
        }
    }

    func cardio(_ value: CardioKind) -> String {
        switch value {
        case .treadmill: return text("treadmill")
        case .stairs: return text("stair climber")
        case .rower: return text("rowing machine")
        case .airBike: return text("air bike")
        case .rope: return text("jump rope")
        case .other: return text("other cardio")
        }
    }

    func trait(_ value: CardEngine.Trait) -> String {
        switch value {
        case .leg: return text("Leg Legion")
        case .upper: return text("Upper Artillery")
        case .cardio: return text("Cardio Reactor")
        case .blitz: return text("Zero-Scroll Blitz")
        case .pr: return text("PR High-Roller")
        case .streak: return text("Iron Streak")
        }
    }

    func dropHint(_ value: CardEngine.Trait) -> String {
        switch value {
        case .leg: return text("Find it on leg days")
        case .upper: return text("Find it on upper-body days")
        case .cardio: return text("Find it in cardio workouts")
        case .blitz: return text("Finish with no overtime")
        case .pr: return text("Set a personal record")
        case .streak: return text("Keep a 7-day streak")
        }
    }

    func rarity(_ value: Rarity) -> String {
        switch value {
        case .common: return text("Common")
        case .rare: return text("Rare")
        case .epic: return text("Epic")
        case .legendary: return text("Legendary")
        }
    }
}
