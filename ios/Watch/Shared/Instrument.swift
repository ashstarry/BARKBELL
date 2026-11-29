// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import os

enum Instrument {
  static func note(_ text: String) {
    Logger(subsystem: "app.barkbell.watchlab", category: "probe").notice(
      "\(text, privacy: .public)")
  }
}
