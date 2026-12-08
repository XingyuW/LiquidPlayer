import Foundation

/// The videos the player moves through: the library's order, or shuffled,
/// with repeat. Generic so the rules can be tested without real videos.
struct PlaybackQueue<Item: Equatable>: Equatable {
    enum Repeat: String, CaseIterable, Equatable {
        case off, all, one

        var title: String {
            switch self {
            case .off: "Off"
            case .all: "All"
            case .one: "One"
            }
        }

        var menuTitle: String {
            switch self {
            case .off: "Repeat Off"
            case .all: "Repeat All"
            case .one: "Repeat One"
            }
        }
    }

    /// What to do when the current video ends.
    enum EndAction: Equatable {
        case replay
        case play(Item)
        case stop
    }

    /// In library order.
    let items: [Item]
    /// Indices into `items`, in the order they play.
    private(set) var order: [Int]
    /// Index into `order` of the current item.
    private(set) var position: Int
    private(set) var isShuffled = false
    var repeatMode: Repeat = .off

    /// Starts at `current`, which is added if it is not in `items`.
    init(items: [Item], current: Item) {
        let all = items.contains(current) ? items : [current] + items
        self.items = all
        order = Array(all.indices)
        position = all.firstIndex(of: current) ?? 0
    }

    var current: Item { items[order[position]] }

    private var wraps: Bool { repeatMode == .all && order.count > 1 }
    var hasNext: Bool { position + 1 < order.count || wraps }
    var hasPrevious: Bool { position > 0 || wraps }

    /// Moves to the next item, wrapping round with Repeat All.
    mutating func next() -> Item? {
        guard hasNext else { return nil }
        position = (position + 1) % order.count
        return current
    }

    /// Moves to the previous item, wrapping round with Repeat All.
    mutating func previous() -> Item? {
        guard hasPrevious else { return nil }
        position = (position - 1 + order.count) % order.count
        return current
    }

    /// Shuffling keeps the current item and puts the rest after it in a
    /// random order; turning it off goes back to the library order.
    mutating func setShuffled<G: RandomNumberGenerator>(_ shuffled: Bool, using generator: inout G) {
        let currentIndex = order[position]
        isShuffled = shuffled
        if shuffled {
            let rest = items.indices.filter { $0 != currentIndex }.shuffled(using: &generator)
            order = [currentIndex] + rest
            position = 0
        } else {
            order = Array(items.indices)
            position = currentIndex
        }
    }

    mutating func setShuffled(_ shuffled: Bool) {
        var generator = SystemRandomNumberGenerator()
        setShuffled(shuffled, using: &generator)
    }

    /// Repeat One plays the item again. Otherwise, with continuous playback
    /// on, the queue moves to the next item (wrapping with Repeat All, and a
    /// lone item with Repeat All plays again).
    mutating func endAction(continuous: Bool) -> EndAction {
        switch repeatMode {
        case .one:
            return .replay
        case .all where order.count == 1:
            return .replay
        default:
            guard continuous, let item = next() else { return .stop }
            return .play(item)
        }
    }
}
