import Foundation

/// One subtitle shown from `start` to `end` (seconds of the video), as runs
/// of text with the little styling subtitle files carry.
struct SubtitleCue: Equatable {
    /// Where a cue asks to be shown. Most say nothing and sit at the bottom.
    enum Placement: Equatable {
        case bottom
        case top
    }

    struct Run: Equatable {
        var text: String
        var isItalic = false
        var isBold = false
        var isUnderlined = false
        /// An sRGB color the file gives this text, as 0xRRGGBB.
        var color: UInt32?
    }

    var start: Double
    var end: Double
    var runs: [Run]
    var placement: Placement = .bottom

    init(start: Double, end: Double, runs: [Run], placement: Placement = .bottom) {
        self.start = start
        self.end = end
        self.runs = runs
        self.placement = placement
    }

    /// A plain-text cue.
    init(start: Double, end: Double, text: String, placement: Placement = .bottom) {
        self.init(start: start, end: end, runs: [Run(text: text)], placement: placement)
    }

    /// The text without styling; lines are separated by "\n".
    var text: String { runs.map(\.text).joined() }

    func isShowing(at time: Double) -> Bool {
        time >= start && time < end
    }
}

extension Array where Element == SubtitleCue {
    /// The cues showing at `time`, in file order.
    func showing(at time: Double) -> [SubtitleCue] {
        filter { $0.isShowing(at: time) }
    }

    /// The next time after `time` at which a cue starts or ends, or nil
    /// when nothing changes after it.
    func nextChange(after time: Double) -> Double? {
        var next: Double?
        for cue in self {
            for edge in [cue.start, cue.end] where edge > time {
                if next == nil || edge < next! { next = edge }
            }
        }
        return next
    }

    /// Sorted by start, with empty cues and cues that end before they
    /// start left out.
    func normalized() -> [SubtitleCue] {
        filter { $0.end > $0.start && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)
    }
}
