// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Why an effect contributed or was suppressed at settlement.
public enum TriggerStatus: Sendable { case fired, unmet, insufficientEffort, unwellExit }

/// Per-effect progress and resulting operand. Failed effects have zero stacks.
public struct EffectResult: Sendable {
    public let effect: Effect
    public let check: ConditionCheck
    public var observed: Double? { check.observed }
    public let status: TriggerStatus
    public let stacks: Int
    public let operand: Double
}

/// Card effects in deck order, suitable for replay on the result screen.
public struct CardContribution: Sendable {
    public let equipped: EquippedCard
    public let results: [EffectResult]
}

/// The applicable faction tier and all its conditional results.
public struct TraitBonus: Sendable {
    public let trait: Trait
    public let pieces: Int
    public let results: [EffectResult]
}

/// Effort, score operands and reward modifiers produced by deterministic scoring.
public struct ScoreBreakdown: Sendable {
    public let workout: WorkoutSummary
    public let base, flat, add, times: Double
    public let contributions: [CardContribution]
    public let activeTraits: [TraitBonus]
    public let extraPackChance: Double
    public let upgradeOnePack: Bool
    /// Full precision, rounded only by the presenting client.
    public var final: Double { ScoreEngine.final(base: base, flat: flat, add: add, times: times) }
}

/// Append already evaluated effects in deck order, then faction order. This is also the settlement arithmetic:
/// previews can reuse evaluations without changing floating-point order or stacking rules.
public struct ScoreOperands: Sendable {
    private let base: Double
    public private(set) var flat = 0.0, add = 0.0, times = 1.0, upgradeOnePack = false
    private var missChance = 1.0
    public var extraPackChance: Double { 1 - missChance }
    public var final: Double { ScoreEngine.final(base: base, flat: flat, add: add, times: times) }

    /// Start with the base from this workout's engine breakdown.
    public init(base: Double) { self.base = base }

    /// Add one card or faction's effects in their original rule order.
    public mutating func apply(_ results: [EffectResult]) {
        for result in results where result.status == .fired {
            switch result.effect.kind {
            case .flat, .baseFraction, .cardioFraction: flat += result.operand
            case .add: add += result.operand
            case .times: times *= result.operand
            case .extraPack: missChance *= 1 - result.operand
            case .upgradePack: upgradeOnePack = true
            }
        }
    }
}

/// Rulebook v1 settlement, independent of storage and clocks.
public enum ScoreEngine {
    /// Apply the three operations in their published order.
    public static func final(base: Double, flat: Double, add: Double, times: Double) -> Double {
        (base + flat) * (1 + add) * times
    }

    /// Evaluate all selected cards and the highest active faction tier.
    public static func score(_ workout: WorkoutSummary, deck: Deck) -> ScoreBreakdown {
        let base = workout.effort
        func evaluate(_ effect: Effect) -> EffectResult {
            let check = effect.condition.check(workout)
            let measured = check.observed ?? 0
            let status: TriggerStatus
            if !workout.eligible {
                status = .insufficientEffort
            } else if workout.unwellExit {
                status = .unwellExit
            } else {
                status = check.matched ? .fired : .unmet
            }
            let units = effect.perUnits.map { floor(measured / $0) } ?? 1
            let stacks = status == .fired ? Int(min(units, Double(effect.maxStacks ?? Int.max / 2))) : 0
            var operand = effect.amount * Double(stacks)
            if effect.kind == .baseFraction { operand *= base }
            if effect.kind == .cardioFraction { operand *= (workout.cardioBase * workout.effortFactor) }
            return EffectResult(effect: effect, check: check, status: status, stacks: stacks, operand: operand)
        }
        let contributions = deck.cards.map {
            CardContribution(equipped: $0, results: $0.card.effects(at: $0.star).map(evaluate))
        }
        let traits = Trait.allCases.compactMap { trait -> TraitBonus? in
            let count = deck.cards.filter { $0.card.trait == trait }.count
            guard count >= 2 else { return nil }
            return TraitBonus(trait: trait, pieces: count, results: bonus(trait, count).map(evaluate))
        }
        var operands = ScoreOperands(base: base)
        for card in contributions { operands.apply(card.results) }
        for trait in traits { operands.apply(trait.results) }
        return ScoreBreakdown(
            workout: workout, base: base, flat: operands.flat, add: operands.add, times: operands.times,
            contributions: contributions, activeTraits: traits,
            extraPackChance: operands.extraPackChance, upgradeOnePack: operands.upgradeOnePack)
    }

    package static func bonus(_ trait: Trait, _ pieces: Int) -> [Effect] {
        func e(
            _ kind: EffectKind, _ amount: Double, _ metric: Metric = .fact(kind: .always), _ minimum: Double = 1,
            per: Double? = nil, cap: Int? = nil
        ) -> Effect {
            Effect(
                kind: kind, amount: amount, condition: Condition(metric: metric, minimum: minimum),
                perUnits: per, maxStacks: cap)
        }
        // DECISION: Three-piece effects replace the two-piece table entry (simulation's last row).
        switch (trait, pieces == 3) {
        case (.leg, false): return [e(.add, 1.5, .lowerSets)]
        case (.leg, true): return [e(.flat, 500, .lowerSets, per: 1), e(.add, 3.5)]
        case (.upper, false): return [e(.flat, 250, .upperSets, per: 1)]
        case (.upper, true): return [e(.times, 2.2, .fact(kind: .upperAboveAverage))]
        case (.cardio, false): return [e(.cardioFraction, 1), e(.add, 1.2)]
        case (.cardio, true): return [e(.extraPack, 1, .cardioMinutes(anyOf: []), 15)]
        case (.blitz, false): return [e(.add, 0.2, .fact(kind: .punctual), per: 1, cap: 15)]
        case (.blitz, true): return [e(.times, 2.5, .fact(kind: .zeroOvertime))]
        case (.pr, false): return [e(.add, 2, .records)]
        case (.pr, true): return [e(.times, 3, .records), e(.upgradePack, 1, .records)]
        case (.streak, false): return [e(.add, 0.3, .fact(kind: .streakDays), 3, per: 3, cap: 10)]
        case (.streak, true):
            return [e(.baseFraction, 1, .fact(kind: .streakDays), 14), e(.add, 3, .fact(kind: .streakDays), 14)]
        }
    }
}
