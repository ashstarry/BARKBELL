// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData

/// Per-profile programme rotation and setup status. Calibration remains in the device-only store.
@Model public final class TrainingProgramJournal {
    public var id: UUID = UUID()
    public var payload: Data = Data()
    public init() {}
}

/// Per-workout target snapshots, timer anchors and progress evidence, keyed by the workout UUID.
@Model public final class ActiveTrainingJournal {
    public var id: UUID = UUID()
    public var payload: Data = Data()
    public init() {}
}
