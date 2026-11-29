// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
  import Foundation

  struct HealthEvidence: Codable {
    let externalID: String
    let workout: UUID
    let count: Int
    let samples: Int
  }

#endif
