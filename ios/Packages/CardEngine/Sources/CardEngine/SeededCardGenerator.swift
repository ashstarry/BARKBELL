// SPDX-License-Identifier: AGPL-3.0-only
/// A serializable SplitMix64 stream for replayable pack openings and reward rolls.
/// Persist awarded cards with the inventory transaction; the seed is also useful
/// for previews and tests. All APIs accept other RandomNumberGenerator types.
public struct SeededCardGenerator: RandomNumberGenerator, Codable, Sendable {
    private var state: UInt64

    /// Begin a deterministic stream at the caller's seed.
    public init(seed: UInt64) { state = seed }

    /// Advance the stream by one 64-bit word.
    public mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var word = state
        word = (word ^ (word >> 30)) &* 0xbf58_476d_1ce4_e5b9
        word = (word ^ (word >> 27)) &* 0x94d0_49bb_1331_11eb
        return word ^ (word >> 31)
    }
}
