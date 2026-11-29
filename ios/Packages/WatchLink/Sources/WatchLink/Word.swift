// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Fixed wrist vocabulary. Spanish as reviewed in COPY-002 (`assets/production/copy/watch_words.json`).
public enum WristWord: String, CaseIterable, Sendable {
  case join, go, card, record, hey, moveIt, done, work, start, log, goNow, finish, keepGoing, moves,
    skip, unwell, undo, crown, allIn, load, bodyweight, seconds, rest, next, last, today, restDay,
    restUp, onTime, over, waiting, byPlan, logged, add
  /// Return the fixed word for the selected app language.
  public func text(_ language: Language) -> String {
    let pair: (String, String) =
      switch self {
      case .join: ("IT’S ON!", "¡VAMOS!")
      case .go: ("GO!", "¡YA!")
      case .card: ("CARD!", "¡CARTA!")
      case .record: ("NEW PR!", "¡RÉCORD!")
      case .hey: ("HEY!", "¡OYE!")
      case .moveIt: ("MOVE IT!", "¡MUÉVETE!")
      case .done: ("DONE!", "¡LISTO!")
      case .work: ("WORK!", "¡DALE!")
      case .start: ("LET’S GO", "VAMOS")
      case .log: ("LOG SET", "ANOTAR")
      case .goNow: ("GO NOW", "EMPEZAR")
      case .finish: ("FINISH", "TERMINAR")
      case .keepGoing: ("KEEP GOING", "SEGUIR")
      case .moves: ("MOVES", "EJERCICIOS")
      case .skip: ("SKIP SET", "SALTAR")
      case .unwell: ("NOT FEELING WELL", "ME SIENTO MAL")
      case .undo: ("UNDO", "DESHACER")
      case .crown: ("TURN THE CROWN", "GIRA LA CORONA")
      case .allIn: ("ALL SETS IN.", "SERIES LISTAS.")
      case .load: ("LOAD", "CARGA")
      case .bodyweight: ("BW", "PC")
      case .seconds: ("SEC", "SEG")
      case .rest: ("REST", "DESCANSO")
      case .next: ("NEXT", "SIGUIENTE")
      case .last: ("LAST", "ANTERIOR")
      case .today: ("TODAY", "HOY")
      case .restDay: ("REST DAY", "DÍA LIBRE")
      case .restUp: ("REST UP.", "DESCANSA.")
      case .onTime: ("ON TIME", "A TIEMPO")
      case .over: ("OVER", "EXTRA")
      case .waiting: ("WAITING", "EN ESPERA")
      case .byPlan: ("BY PLAN", "DEL PLAN")
      case .logged: ("LOGGED", "ANOTADAS")
      case .add: ("+ SET", "+ SERIE")
      }
    return language == .english ? pair.0 : pair.1
  }
}
