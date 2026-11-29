// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import Foundation
import XCTest
@testable import BARKBELL

final class CardFormatterTests: XCTestCase {
    let en = CardEffectFormatter(locale: Locale(identifier: "en_US"))
    let es = CardEffectFormatter(locale: Locale(identifier: "es_MX"))

    private func fixture(_ metric: String, minimum: Double = 1, maximum: Double? = nil, strict: Bool = false) throws -> Condition {
        let bound = maximum.map { ",\"maximum\":\($0)" } ?? ""
        let json = "{\"metric\":\(metric),\"minimum\":\(minimum)\(bound),\"strictMinimum\":\(strict)}"
        return try JSONDecoder().decode(Condition.self, from: Data(json.utf8))
    }

    func testEveryFactHasItsOwnBilingualMeaning() throws {
        let phrases = [
            ("full", "entire workout", "todo el entrenamiento"),
            ("allPlannedSets", "every planned set", "todas las series"),
            ("streakDays", "streak", "racha"),
            ("punctual", "15 seconds", "15 segundos"),
            ("zeroOvertime", "grace period", "margen de 15"),
            ("firstThreeClean", "first three", "tres primeras"),
            ("volumeSteps", "four-week", "cuatro semanas"),
            ("upperAboveAverage", "upper-body", "tren superior"),
            ("startMinute", "Start", "Empieza"),
            ("endMinute", "Finish", "Termina"),
            ("endWeekday", "Sunday", "domingo"),
            ("durationPercent", "planned time", "tiempo previsto"),
            ("warmThenTarget", "warm-up", "calentamiento"),
            ("sleepHours", "Sleep", "Duerme"),
            ("firstWorkoutAfterShieldDays", "shield days", "días con el escudo"),
            ("daysSinceShieldBonus", "shield bonuses", "bonificaciones del escudo"),
            ("usedSubstitute", "substitution", "alternativo"),
            ("outdoorSyncThisWeek", "outdoor", "aire libre"),
            ("strengthCompletedThisWeek", "strength", "fuerza"),
            ("perfectWeekEnd", "perfect week", "semana perfecta"),
            ("sharedPlan", "Share a plan", "Comparte un plan"),
            ("traded", "Trade a card", "Intercambia una carta"),
            ("posted", "card poster", "cartel de cartas"),
            ("note", "pinned note", "nota fijada"),
            ("headphones", "headphone coaching", "audífonos")
        ]
        for (fact, english, spanish) in phrases {
            let condition = try fixture("{\"fact\":{\"kind\":\"\(fact)\"}}")
            XCTAssertTrue(en.condition(condition).contains(english), "\(fact): \(en.condition(condition))")
            XCTAssertTrue(es.condition(condition).contains(spanish), "\(fact): \(es.condition(condition))")
        }
        let always = try fixture(#"{"fact":{"kind":"always"}}"#)
        XCTAssertEqual(en.condition(always), "")
        XCTAssertEqual(es.condition(always), "")
    }

    func testSetsExercisesTrailingSetsAndCardioFiltersInBothLanguages() throws {
        let catalog = try CardCatalog()
        for (id, english, spanish) in [
            ("002", "squats", "sentadillas"), ("020", "different exercise", "ejercicio distinto"),
            ("038", "consecutive planned sets", "series programadas consecutivas"), ("019", "continuous cardio minutes", "minutos seguidos"),
            ("003", "stair climber", "escaladora"), ("028", "130–155 bpm", "130–155 lpm"),
            ("051", "warm-ups count", "incluye calentamientos"),
            ("018", "1–5 reps", "1–5 repeticiones"), ("016", "weight machines", "máquinas de fuerza"),
            ("056", "11:30", "11:30"), ("013", "08:59", "08:59"),
            ("022", "lower body", "tren inferior"),
            ("040", "Meet any one", "Cumple una"), ("053", "jump rope", "saltar la cuerda"),
            ("017", "Log some cardio", "Registra algo de cardio")
        ] {
            let effect = try XCTUnwrap(catalog[id]?.effects(at: .one).first)
            XCTAssertTrue(en.description(of: effect).contains(english), id)
            XCTAssertTrue(es.description(of: effect).contains(spanish), id)
        }
        let outside = try fixture(#"{"sets":{"matching":{"planned":false,"minimumReps":6}}}"#, minimum: 2, maximum: 5, strict: true)
        for (formatter, strictBounds, filter) in [(en, "over 2 and up to 5", "excluding planned sets"), (es, "más de 2 y hasta 5", "sin series programadas")] {
            XCTAssertTrue(formatter.condition(outside).contains(strictBounds))
            XCTAssertTrue(formatter.condition(outside).contains(filter))
        }
    }

    func testScalingAndEveryEffectKindInBothLanguages() throws {
        let catalog = try CardCatalog()
        for (id, english, spanish) in [
            ("002", "per qualifying set", "por cada serie"),
            ("005", "up to 4 times", "hasta 4 veces"),
            ("007", "5%", "5%"),
            ("008", "Multiply your score", "Multiplica tu puntuación"),
            ("060", "15%", "15%")
        ] {
            let effect = try XCTUnwrap(catalog[id]?.effects(at: .one).first)
            XCTAssertTrue(en.description(of: effect).contains(english), id)
            XCTAssertTrue(es.description(of: effect).contains(spanish), id)
        }
        let bonus = try XCTUnwrap(catalog["008"]?.effects(at: .one).last)
        XCTAssertTrue(en.description(of: bonus).contains("35% chance"))
        XCTAssertTrue(es.description(of: bonus).contains("35% de probabilidad"))
        for (kind, enPhrase, esPhrase) in [("upgradePack", "Upgrade one pack", "Mejora un sobre"), ("cardioFraction", "100% of your cardio points", "100% de tus puntos de cardio")] {
            let json = "{\"kind\":\"\(kind)\",\"amount\":1,\"condition\":{\"metric\":{\"fact\":{\"kind\":\"always\"}},\"minimum\":1}}"
            let effect = try JSONDecoder().decode(Effect.self, from: Data(json.utf8))
            XCTAssertTrue(en.description(of: effect).contains(enPhrase), kind)
            XCTAssertTrue(es.description(of: effect).contains(esPhrase), kind)
        }
    }

    func testAllSixtyCardsPrintAtEveryRankWithoutUnresolvedPlaceholders() throws {
        let catalog = try CardCatalog()
        for card in catalog.cards {
            for star in Star.allCases {
                for effect in card.effects(at: star) {
                    let first = en.description(of: effect), second = es.description(of: effect)
                    XCTAssertFalse(first.isEmpty || second.isEmpty)
                    XCTAssertNotEqual(first, second, card.id)
                    XCTAssertFalse(first.contains("%@") || second.contains("%@"), card.id)
                }
            }
        }
    }
}
