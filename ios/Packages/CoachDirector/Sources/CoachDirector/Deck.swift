// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A persisted, weighted permutation. Temporarily ineligible cards remain in the
/// pile. A pack update can retire or introduce IDs without resetting old cards.
public struct ShuffleDeck: Codable, Sendable {
    private var members: Set<String> = []
    private var remaining: [String] = []
    private var tail: [String] = []

    /// Begin with an empty pile. The first eligible deal seeds the shuffle.
    public init() {}

    /// Deal one eligible ID. Positive weights affect order only. Across the
    /// seam, protect the previous two cards whenever pool size permits.
    public mutating func deal<R: RandomNumberGenerator>(
        weights: [String: Int], eligible: Set<String>, using rng: inout R
    ) -> String? {
        let pool = Set(weights.keys.filter { weights[$0, default: 0] > 0 })
        remaining.removeAll { !pool.contains($0) }
        let new = pool.subtracting(members)
        guard !eligible.isDisjoint(with: pool) else { return nil }
        members = pool
        let fresh = remaining.isEmpty && new.isEmpty ? pool : new
        if !fresh.isEmpty {
            // Exponential race: sampling without replacement with positive weights.
            let shuffled = fresh.sorted().map { id in
                (id, -log(Double.random(in: Double.leastNormalMagnitude...1, using: &rng)) / Double(weights[id]!))
            }.sorted { $0.1 < $1.1 }.map(\.0)
            remaining.append(contentsOf: shuffled)
            if fresh == pool {
                // DECISION: protect the last two when enough alternatives exist.
                let recent = Set(tail.suffix(min(2, max(0, pool.count - 1))))
                remaining = remaining.filter { !recent.contains($0) } + remaining.filter { recent.contains($0) }
            }
        }
        guard let index = remaining.firstIndex(where: {
            eligible.contains($0) && $0 != tail.last
        }) else { return nil }
        let id = remaining.remove(at: index)
        tail = Array((tail + [id]).suffix(2))
        return id
    }
}
