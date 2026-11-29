// SPDX-License-Identifier: AGPL-3.0-only
import ActivityKit
import Foundation

struct ProbeActivity: ActivityAttributes {
  struct ContentState: Codable, Hashable { let deadline: Date }
}
