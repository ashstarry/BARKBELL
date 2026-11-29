// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// The watch app's root view. The screens team replaces the body; the engine team does not edit this file.
struct WatchRoot: View {
  @ObservedObject var engine: WristEngine
  init(engine: WristEngine) {
    self.engine = engine
    Lettering.register()
  }
  var body: some View {
    #if DEBUG
      if let screen = FixtureArguments.screen {
        FixtureHost(id: screen)
      } else if FixtureArguments.all.contains("--diagnostics") {
        EngineDiagnostics(engine: engine)
      } else {
        LiveRoot(engine: engine)
      }
    #else
      LiveRoot(engine: engine)
    #endif
  }
}
