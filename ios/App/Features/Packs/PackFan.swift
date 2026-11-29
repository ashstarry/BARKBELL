// SPDX-License-Identifier: AGPL-3.0-only

/// The face-down fan of an opened pack (TASK-025 item 4, docs/02 §5.52): which card sits where and which are turned.
/// A tap on a face-down card turns that card; a tap anywhere else turns the next face-down card in the order
/// middle, left, right. The card being turned always moves to the middle (the front slot, where the reveal effects
/// are drawn) and the card that stood there takes its place.
struct PackFan: Equatable {
    /// `slots[slot]` is the card index at that fan slot: 0 the middle (front), 1 the left, 2 the right
    /// (`PackOpeningView.fanPlace`). With two cards, slot 1 is the one tucked behind; with one, only the middle.
    private(set) var slots: [Int]
    /// Card indices in the order they were turned.
    private(set) var order: [Int] = []

    init(count: Int) { slots = Array(0..<max(0, count)) }

    var turned: Int { order.count }
    /// The card turned last (shown in the middle with its effects).
    var current: Int? { order.last }
    var allTurned: Bool { order.count == slots.count }

    func isTurned(_ card: Int) -> Bool { order.contains(card) }
    func slot(of card: Int) -> Int { slots.firstIndex(of: card) ?? 0 }

    /// The card a tap turns: the tapped card when it is still face down, otherwise (a tap elsewhere, or on a card
    /// already face up) the next face-down card in the order middle, left, right. Nil when all are turned.
    // DECISION: a tap on a card that is already face up counts as a tap "anywhere else" (it turns the next one).
    func target(tapped card: Int?) -> Int? {
        if let card, slots.contains(card), !isTurned(card) { return card }
        return slots.first { !isTurned($0) }
    }

    /// Turns `card` face up and brings it to the middle.
    mutating func turn(_ card: Int) {
        guard !isTurned(card), let from = slots.firstIndex(of: card) else { return }
        slots.swapAt(0, from)
        order.append(card)
    }
}
