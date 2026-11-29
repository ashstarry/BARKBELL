// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym frontend/src/lib/workout-model.js at e4a68a94.
import Foundation

/// A logged set or side with its open-ended saved fields. Edits preserve unrecognized metadata.
public struct WorkoutSetRecord: Codable, Equatable, Sendable {
    /// Original persisted keys and values, including extension metadata.
    public var fields: [String: JSONValue]

    /// Creates a row from imported fields or an empty work set.
    public init(_ fields: [String: JSONValue] = [:]) { self.fields = fields }

    /// Starts a reps row in the workout's recording unit. A completion time marks it done.
    public init(repetitions: Int, load: Mass, recordingUnit: MassUnit, completedAt: Date? = nil) {
        fields = [
            "r": .number(Double(repetitions)), "w": .number(load.value(in: recordingUnit)),
            "done": .bool(completedAt != nil),
        ]
        if let completedAt { fields["at"] = .number(completedAt.timeIntervalSince1970 * 1000) }
    }

    /// Decodes the original flat object.
    public init(from decoder: Decoder) throws { fields = try [String: JSONValue](from: decoder) }

    /// Writes the flat object back for persistence.
    public func encode(to encoder: Encoder) throws { try fields.encode(to: encoder) }
}

/// The limb selected in an independently logged, unilateral set.
public enum WorkoutSide: String, Sendable {
    /// Left limb.
    case left = "L"
    /// Right limb.
    case right = "R"
}

/// Mutations of straight, drop, rest-pause and per-side sets.
public enum WorkoutSetEdit: Sendable {
    /// Toggles the optional work-set failure flag.
    case toggleFailure
    /// Splits an ordinary set into independent limb records.
    case makeSideSet
    /// Recomputes parent scalars from the two limb records.
    case syncSides
    /// Marks a user-edited ramp field for reuse in future sessions.
    case markWarmupEdited(field: String?)
    /// Appends a drop at the given mass and rep count.
    case addDrop(weight: Mass, reps: Double)
    /// Appends a rest-pause burst with its recovery time in seconds.
    case addCluster(reps: Double, restSeconds: Double)
    /// Removes a zero-based drop.
    case removeDrop(index: Int)
    /// Removes a zero-based burst.
    case removeCluster(index: Int)
    /// Replaces specified stored fields of a drop.
    case patchDrop(index: Int, fields: [String: JSONValue])
    /// Replaces specified stored fields of a burst.
    case patchCluster(index: Int, fields: [String: JSONValue])
    /// Updates one persisted limb field and resynchronizes the aggregate.
    case setSideField(WorkoutSide, field: String, value: JSONValue)
    /// Toggles the completion tick of a single limb.
    case toggleSide(WorkoutSide)
    /// Adds a percentage drop to each limb using the optional load grid.
    case addSideDrop(percent: Double, grid: Mass?)
    /// Removes the same indexed drop on both limbs.
    case removeSideDrop(index: Int)
    /// Updates a drop on just one limb.
    case patchSideDrop(WorkoutSide, index: Int, fields: [String: JSONValue])
    /// Adds a burst to both limbs, recording the rest duration in seconds.
    case addSideCluster(restSeconds: Double)
    /// Removes a burst from both limbs and adjusts both rep totals.
    case removeSideCluster(index: Int)
    /// Updates one limb’s burst reps and its total reps.
    case setSideCluster(WorkoutSide, index: Int, reps: Double)

    fileprivate func invocation(in unit: MassUnit) -> (String, [JSONValue]) {
        switch self {
        case .toggleFailure: return ("toggleFailure", [])
        case .makeSideSet: return ("makeSideSet", [])
        case .syncSides: return ("syncSideAggregate", [])
        case .markWarmupEdited(let field): return ("markWarmupEdited", field.map { [.string($0)] } ?? [])
        case .addDrop(let w, let r): return ("addDrop", [["w": .number(w.value(in: unit)), "r": .number(r)]])
        case .addCluster(let r, let sec): return ("addCluster", [["r": .number(r), "restSec": .number(sec)]])
        case .removeDrop(let i): return ("removeDropAt", [.number(Double(i))])
        case .removeCluster(let i): return ("removeClusterAt", [.number(Double(i))])
        case .patchDrop(let i, let fields): return ("setDropAt", [.number(Double(i)), .object(fields)])
        case .patchCluster(let i, let fields): return ("setClusterAt", [.number(Double(i)), .object(fields)])
        case .setSideField(let side, let field, let value):
            return ("setSideField", [.string(side.rawValue), .string(field), value])
        case .toggleSide(let side): return ("toggleSide", [.string(side.rawValue)])
        case .addSideDrop(let pct, let grid):
            return ("addSideDrop", [.number(pct), grid.map { .number($0.value(in: unit)) } ?? .null])
        case .removeSideDrop(let i): return ("removeSideDropAt", [.number(Double(i))])
        case .patchSideDrop(let side, let i, let fields):
            return ("setSideDropAt", [.string(side.rawValue), .number(Double(i)), .object(fields)])
        case .addSideCluster(let sec): return ("addSideCluster", [.number(sec)])
        case .removeSideCluster(let i): return ("removeSideClusterAt", [.number(Double(i))])
        case .setSideCluster(let side, let i, let r):
            return ("setSideClusterAt", [.string(side.rawValue), .number(Double(i)), .number(r)])
        }
    }
}

/// Session-owned editor for complex set shapes. The JS context is isolated to this instance.
/// Live Activities and widgets use only WorkoutModel's pure Swift readers.
public final class WorkoutSetEditor {
    private let script: ScriptModule

    /// Creates one editor for the lifetime of the workout logger.
    public init() throws { script = try ScriptModule(resource: "WorkoutEdits") }

    /// Applies an immutable edit and returns a row with its scalar and side fields synchronized.
    public func apply(_ edit: WorkoutSetEdit, to row: WorkoutSetRecord, unit: MassUnit = .kg) throws -> WorkoutSetRecord
    {
        let (name, args) = edit.invocation(in: unit)
        guard case .object(let fields) = try editRow(name, [.object(row.fields)] + args) else {
            throw CocoaError(.coderInvalidValue)
        }
        return WorkoutSetRecord(fields)
    }

    /// Appends symmetric drops on the user's actual plate grid, retaining independent left and right loads.
    public func addSideDrop(
        to row: WorkoutSetRecord, percent: Double, unit: MassUnit = .kg, snap: @escaping (Mass) -> Mass
    ) throws -> WorkoutSetRecord {
        let value = JSONValue.object(row.fields)
        guard WorkoutModel.isSideSet(value) else { return row }
        var next = try apply(.addSideDrop(percent: percent, grid: nil), to: row)
        for side in [WorkoutSide.left, .right] {
            let limb = value["sides"]?[side.rawValue] ?? .null
            let drops = WorkoutModel.dropsOf(limb)
            let previous = (drops.last?["w"] ?? limb["w"])?.workoutNumber ?? 0
            let weight = WorkoutModel.nextDropWeight(Mass(previous, unit: unit), percent: percent, snap: snap).value(
                in: unit)
            let index = (limb["drops"]?.workoutArray ?? []).count
            next = try apply(.patchSideDrop(side, index: index, fields: ["w": .number(weight)]), to: next)
        }
        return next
    }

    func editRow(_ name: String, _ arguments: [JSONValue]) throws -> JSONValue { try script.call(name, arguments) }
}
