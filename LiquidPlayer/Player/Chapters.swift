import Foundation

/// A named part of a video, from the file's own chapter list.
struct Chapter: Equatable {
    let title: String
    let start: Double
    /// Where the next chapter starts, or the video's end.
    let end: Double

    /// The chapter playing at `time`: the last one starting at or before it.
    static func index(at time: Double, in chapters: [Chapter]) -> Int? {
        // A little early, so a seek that lands a hair before a start counts.
        chapters.lastIndex { $0.start <= time + 0.05 }
    }

    /// Chapters as engines report them: sorted, untitled ones named by
    /// number, and each ending where the next starts (the last at `duration`).
    static func normalized(_ raw: [(title: String?, start: Double)], duration: Double) -> [Chapter] {
        let sorted = raw.filter { $0.start.isFinite && $0.start >= 0 }.sorted { $0.start < $1.start }
        return sorted.enumerated().map { index, chapter in
            let next = index + 1 < sorted.count ? sorted[index + 1].start : max(duration, chapter.start)
            let title = chapter.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Chapter(title: title?.isEmpty == false ? title! : "Chapter \(index + 1)",
                           start: chapter.start, end: next)
        }
    }
}

/// An intro or end credits the player offers to skip, found from chapter names.
struct SkippableSegment: Equatable {
    enum Kind: Equatable {
        case intro, credits
    }

    let kind: Kind
    let start: Double
    let end: Double

    var buttonTitle: String { kind == .intro ? "Skip Intro" : "Skip Credits" }

    private static let introWords: Set<String> = ["intro", "introduction", "opening", "op", "recap", "previously", "prologue"]
    private static let creditsWords: Set<String> = ["credits", "credit", "ending", "ed", "outro", "epilogue", "closing"]

    /// The kind a chapter title suggests, if any. "Opening Credits" is an
    /// intro; "End Credits" and "Closing" are credits.
    static func kind(of title: String) -> Kind? {
        let words = Set(title.lowercased().split { !$0.isLetter }.map(String.init))
        if !words.isDisjoint(with: introWords) { return .intro }
        if !words.isDisjoint(with: creditsWords) { return .credits }
        return nil
    }

    static func find(in chapters: [Chapter]) -> [SkippableSegment] {
        chapters.compactMap { chapter in
            guard let kind = kind(of: chapter.title), chapter.end - chapter.start >= 2 else { return nil }
            return SkippableSegment(kind: kind, start: chapter.start, end: chapter.end)
        }
    }

    /// The segment playing at `time`, until its last second (no point
    /// offering to skip what is about to end).
    static func active(at time: Double, in segments: [SkippableSegment]) -> SkippableSegment? {
        segments.first { $0.start <= time && time < $0.end - 1 }
    }
}
