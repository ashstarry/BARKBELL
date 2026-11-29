// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
  import Foundation

  enum ScenarioArguments {
    private struct Configuration: Decodable {
      let arguments: [String]
      let expires: TimeInterval
    }
    /// An OS-initiated health recovery may relaunch a simulator process without its test argv.
    /// This file carries only test case and run tag. All workout data travels over the real link.
    static let current: [String] = {
      let specified = CommandLine.arguments
      #if DEBUG && targetEnvironment(simulator)
        if let data = try? Data(
          contentsOf: URL.documentsDirectory.appending(path: "watchlab-scenario.json")),
          let config = try? JSONDecoder().decode(Configuration.self, from: data),
          config.expires > Date().timeIntervalSince1970
        {
          return [specified[0]] + config.arguments
        }
      #endif
      return specified
    }()
  }

#endif
