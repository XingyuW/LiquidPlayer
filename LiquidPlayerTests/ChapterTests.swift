import Foundation
import Testing
@testable import LiquidPlayer

@Suite("Chapters and skippable segments")
struct ChapterTests {
    let chapters = Chapter.normalized([
        (title: "Part Two", start: 30), (title: "Intro", start: 0),
        (title: "End Credits", start: 50), (title: "Part One", start: 10),
    ], duration: 60)

    @Test func normalizedSortsAndEndsEachChapterAtTheNext() {
        #expect(chapters.map(\.title) == ["Intro", "Part One", "Part Two", "End Credits"])
        #expect(chapters.map(\.end) == [10, 30, 50, 60])
    }

    @Test func untitledChaptersAreNumbered() {
        let list = Chapter.normalized([(title: nil, start: 0), (title: "  ", start: 5)], duration: 9)
        #expect(list.map(\.title) == ["Chapter 1", "Chapter 2"])
    }

    @Test func badStartsAreDropped() {
        let list = Chapter.normalized([(title: "A", start: .nan), (title: "B", start: -1), (title: "C", start: 2)], duration: 9)
        #expect(list == [Chapter(title: "C", start: 2, end: 9)])
    }

    @Test func currentChapter() {
        #expect(Chapter.index(at: 0, in: chapters) == 0)
        #expect(Chapter.index(at: 29.9, in: chapters) == 1)
        #expect(Chapter.index(at: 30, in: chapters) == 2)
        #expect(Chapter.index(at: 59, in: chapters) == 3)
        #expect(Chapter.index(at: 5, in: []) == nil)
    }

    @Test("Chapter titles", arguments: [
        ("Intro", SkippableSegment.Kind.intro), ("Opening Credits", .intro), ("OP", .intro),
        ("Previously on…", .intro), ("Recap", .intro),
        ("End Credits", .credits), ("Ending", .credits), ("ED", .credits), ("Outro", .credits),
        ("Closing", .credits),
    ])
    func recognisedTitles(title: String, kind: SkippableSegment.Kind) {
        #expect(SkippableSegment.kind(of: title) == kind)
    }

    @Test("Titles that are not intros or credits", arguments: ["Part One", "Chapter 3", "Introspection", "Edward", "Opera"])
    func otherTitles(title: String) {
        #expect(SkippableSegment.kind(of: title) == nil)
    }

    @Test func segmentsAndWhenTheyAreOffered() {
        let segments = SkippableSegment.find(in: chapters)
        #expect(segments == [
            SkippableSegment(kind: .intro, start: 0, end: 10),
            SkippableSegment(kind: .credits, start: 50, end: 60),
        ])
        #expect(SkippableSegment.active(at: 3, in: segments)?.kind == .intro)
        #expect(SkippableSegment.active(at: 9.5, in: segments) == nil)
        #expect(SkippableSegment.active(at: 20, in: segments) == nil)
        #expect(SkippableSegment.active(at: 50, in: segments)?.buttonTitle == "Skip Credits")
    }

    @Test func veryShortSegmentsAreIgnored() {
        let list = Chapter.normalized([(title: "Intro", start: 0), (title: "Main", start: 1.5)], duration: 60)
        #expect(SkippableSegment.find(in: list).isEmpty)
    }
}

@MainActor
@Suite("PlayerController chapters")
struct ControllerChapterTests {
    let chapters = Chapter.normalized([
        (title: "Intro", start: 0), (title: "Part One", start: 10),
        (title: "Part Two", start: 30), (title: "End Credits", start: 50),
    ], duration: 60)

    private func started(autoSkip: Set<SkippableSegment.Kind> = []) async -> (PlayerController, FakeEngine) {
        let engine = FakeEngine()
        engine.loadResult = .success(60)
        let controller = PlayerController(url: URL(filePath: "/tmp/clip.mp4"), startAt: 0, engine: engine)
        controller.autoSkip = autoSkip
        await controller.start(autoplay: true)?.value
        engine.send(.chaptersChanged(chapters))
        engine.calls.removeAll()
        return (controller, engine)
    }

    @Test func chaptersAndCurrentChapter() async {
        let (controller, engine) = await started()
        #expect(controller.chapters.count == 4)
        #expect(controller.skippableSegments.map(\.kind) == [.intro, .credits])
        engine.send(.tick(time: 35, isPlaying: true))
        #expect(controller.currentChapterIndex == 2)
        #expect(controller.activeSegment == nil)
    }

    @Test func goToChapterSeeksToItsStart() async {
        let (controller, engine) = await started()
        controller.goToChapter(3)
        #expect(engine.calls == [.seek(50, precise: true)])
        #expect(controller.currentTime == 50)
        controller.goToChapter(9)
        #expect(engine.calls.count == 1)
    }

    @Test func skipIntroSeeksToItsEnd() async {
        let (controller, engine) = await started()
        engine.send(.tick(time: 2, isPlaying: true))
        #expect(controller.activeSegment?.kind == .intro)
        controller.skipActiveSegment()
        #expect(engine.calls == [.seek(10, precise: true)])
        #expect(controller.endCount == 0)
    }

    @Test func skipCreditsAtTheEndFinishesTheVideo() async {
        let (controller, engine) = await started()
        engine.send(.tick(time: 52, isPlaying: true))
        controller.skipActiveSegment()
        #expect(engine.calls == [.pause, .seek(59.75, precise: true)])
        #expect(controller.endCount == 1)
        #expect(!controller.isPlaying)
        // Playing again starts over, as after a normal end.
        controller.play()
        #expect(controller.currentTime == 0)
    }

    @Test func autoSkipSkipsEachSegmentOnce() async {
        let (controller, engine) = await started(autoSkip: [.intro])
        engine.send(.tick(time: 0.5, isPlaying: true))
        #expect(engine.calls == [.seek(10, precise: true)])
        // Going back into the intro plays it.
        engine.send(.tick(time: 1, isPlaying: true))
        #expect(engine.calls.count == 1)
        // Credits are not in `autoSkip`.
        engine.send(.tick(time: 51, isPlaying: true))
        #expect(engine.calls.count == 1)
        #expect(controller.activeSegment?.kind == .credits)
    }

    @Test func autoSkipWaitsUntilPlaying() async {
        let (_, engine) = await started(autoSkip: [.intro])
        engine.send(.tick(time: 0, isPlaying: false))
        #expect(engine.calls.isEmpty)
    }

    @Test func noSegmentWhileScrubbing() async {
        let (controller, _) = await started()
        controller.beginScrubbing()
        controller.scrub(to: 3)
        #expect(controller.activeSegment == nil)
    }
}

@Test func autoSkipKindsFollowTheSettings() {
    #expect(PlayerSettings.autoSkipKinds(intro: false, credits: false).isEmpty)
    #expect(PlayerSettings.autoSkipKinds(intro: true, credits: false) == [.intro])
    #expect(PlayerSettings.autoSkipKinds(intro: true, credits: true) == [.intro, .credits])
}
