// DIAGNOSTIC UI — to be replaced by the screens team
// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

private struct DiagnosticPrimaryKey: View {
  let title: String
  let action: () -> Void
  var body: some View {
    if #available(watchOS 11, *) {
      Button(title, action: action).handGestureShortcut(.primaryAction)
    } else {
      Button(title, action: action)
    }
  }
}
private struct MainDiagnostic: View {
  let model: MainScreenState
  let focus: (Tile) -> Void
  let primary: () -> Void, confirm: () -> Void, cancel: () -> Void
  var body: some View {
    List {
      if let finish = model.finish {
        Text(verbatim: String(describing: finish))
        DiagnosticPrimaryKey(title: "Confirm", action: confirm)
        Button("Keep going", action: cancel)
      } else {
        if let page = model.page {
          Text(verbatim: String(describing: page))
        } else {
          Text(verbatim: String(describing: model.idle))
        }
        if let context = model.context { Text(verbatim: String(describing: context)) }
        if let draft = model.draft {
          Button("Amount \(draft.amount)") { focus(.amount) }
          if draft.unit != .bodyweight { Button("Weight \(draft.weight)") { focus(.weight) } }
          Text(
            verbatim:
              "Focus \(draft.focus.rawValue), hint \(draft.showCrownHint), teaching tap \(model.teaching)"
          )
        }
        if let interval = model.interval { Text(verbatim: String(describing: interval)) }
        if let splash = model.splash {
          Text(splash.word.text(model.context?.language ?? .english))
          Text(verbatim: String(describing: splash))
        }
        if #available(watchOS 11, *) {
          Button("Primary", action: primary).disabled(model.draft?.provisional == true)
            .handGestureShortcut(.primaryAction)
        } else {
          Button("Primary", action: primary).disabled(model.draft?.provisional == true)
        }
        if let why = model.refusal { Text(why.rawValue) }
        Text(
          verbatim:
            "storageFailed: \(model.storageFailed), healthAccess: \(model.healthAccess.rawValue)")
      }
    }
  }
}
private struct ControlsDiagnostic: View {
  let model: ControlsScreen?
  let finish: (WorkoutExit) -> Void, perform: (Action, Int?) -> Void, authorize: () -> Void
  var body: some View {
    List {
      if let model {
        Text(verbatim: String(describing: model))
        DiagnosticPrimaryKey(title: "Finish", action: { finish(.finish) })
        Button("Unwell") { finish(.unwell) }
        Button("Skip") { perform(.miss, model.currentRow) }
        if let move = model.addTarget { Button("Add set") { perform(.add(move: move), nil) } }
        Button("Undo") { perform(.undo, model.undoRow) }.disabled(model.undoRow == nil)
        ForEach(model.moves, id: \.id) { move in
          Button(move.name) { perform(.select(move: move.id), nil) }
        }
      }
      Button("Health access", action: authorize)
    }
  }
}
struct EngineDiagnostics: View {
  @ObservedObject var engine: WristEngine
  @Environment(\.isLuminanceReduced) var dimmed
  @State private var detents = 0.0
  @State private var pageIndex = 1
  var body: some View {
    TabView(selection: $pageIndex) {
      ControlsDiagnostic(
        model: engine.controls,
        finish: {
          engine.requestFinish($0)
          pageIndex = 1
        },
        perform: { action, row in
          engine.submit(action, row: row)
          if case .select = action { pageIndex = 1 }
        }, authorize: { Task { await engine.requestHealthAccess() } }
      ).tag(0)
      MainDiagnostic(
        model: engine.mainScreen, focus: engine.focus,
        primary: engine.primary,
        confirm: engine.confirmFinish, cancel: engine.cancelFinish
      )
      .focusable().digitalCrownRotation(
        $detents, from: -10000, through: 10000, by: 1, sensitivity: .low, isContinuous: false,
        isHapticFeedbackEnabled: false
      )
      .onChange(of: detents) { a, b in engine.turn(Int(b) - Int(a)) }.tag(1)
    }.tabViewStyle(.page).onOpenURL { url in
      if url.scheme == BuildIdentity.watchURLScheme && url.host == "workout" { pageIndex = 1 }
    }.onChange(of: dimmed, initial: true) { _, value in engine.luminance(value)
    }
  }
}
