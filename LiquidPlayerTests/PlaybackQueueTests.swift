import Foundation
import Testing
@testable import LiquidPlayer

/// A fixed-sequence generator, so shuffles are repeatable.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

@Suite("Playback queue")
struct PlaybackQueueTests {
    let items = ["A", "B", "C", "D"]

    @Test func startsAtTheChosenItem() {
        let queue = PlaybackQueue(items: items, current: "C")
        #expect(queue.current == "C")
        #expect(queue.hasNext && queue.hasPrevious)
    }

    @Test func anItemNotInTheListIsAddedFirst() {
        let queue = PlaybackQueue(items: items, current: "Z")
        #expect(queue.current == "Z")
        #expect(queue.items == ["Z", "A", "B", "C", "D"])
    }

    @Test func nextAndPreviousStopAtTheEndsWithoutRepeat() {
        var queue = PlaybackQueue(items: items, current: "D")
        #expect(!queue.hasNext)
        #expect(queue.next() == nil)
        #expect(queue.current == "D")
        #expect(queue.previous() == "C")
        queue = PlaybackQueue(items: items, current: "A")
        #expect(queue.previous() == nil)
    }

    @Test func repeatAllWrapsBothWays() {
        var queue = PlaybackQueue(items: items, current: "D")
        queue.repeatMode = .all
        #expect(queue.next() == "A")
        #expect(queue.previous() == "D")
    }

    @Test func endActions() {
        var queue = PlaybackQueue(items: items, current: "C")
        #expect(queue.endAction(continuous: false) == .stop)
        #expect(queue.current == "C")
        #expect(queue.endAction(continuous: true) == .play("D"))
        #expect(queue.endAction(continuous: true) == .stop)

        queue.repeatMode = .all
        #expect(queue.endAction(continuous: true) == .play("A"))
        queue.repeatMode = .one
        #expect(queue.endAction(continuous: true) == .replay)
        #expect(queue.endAction(continuous: false) == .replay)
        #expect(queue.current == "A")
    }

    @Test func aLoneItemWithRepeatAllPlaysAgain() {
        var queue = PlaybackQueue(items: ["A"], current: "A")
        queue.repeatMode = .all
        #expect(!queue.hasNext)
        #expect(queue.endAction(continuous: true) == .replay)
    }

    @Test func shuffleKeepsTheCurrentItemFirstAndPlaysEveryItemOnce() {
        var queue = PlaybackQueue(items: items, current: "B")
        var generator = SeededGenerator(state: 42)
        queue.setShuffled(true, using: &generator)
        #expect(queue.isShuffled)
        #expect(queue.current == "B")
        #expect(!queue.hasPrevious)

        var played = [queue.current]
        while let item = queue.next() { played.append(item) }
        #expect(played.count == items.count)
        #expect(Set(played) == Set(items))
    }

    @Test func turningShuffleOffReturnsToLibraryOrderAtTheSameItem() {
        var queue = PlaybackQueue(items: items, current: "B")
        var generator = SeededGenerator(state: 7)
        queue.setShuffled(true, using: &generator)
        _ = queue.next()
        let now = queue.current
        queue.setShuffled(false, using: &generator)
        #expect(!queue.isShuffled)
        #expect(queue.current == now)
        #expect(queue.next() == items.firstIndex(of: now).flatMap { $0 + 1 < items.count ? items[$0 + 1] : nil })
    }
}

@MainActor
@Suite("End of video")
struct EndOfVideoTests {
    @Test func eachEndIsCounted() async {
        let engine = FakeEngine()
        let controller = PlayerController(url: URL(filePath: "/tmp/clip.mp4"), startAt: 0, engine: engine)
        await controller.start(autoplay: true)?.value
        #expect(controller.endCount == 0)
        engine.send(.reachedEnd)
        #expect(controller.endCount == 1)
        #expect(!controller.isPlaying)
        controller.play()
        engine.send(.reachedEnd)
        #expect(controller.endCount == 2)
    }
}
