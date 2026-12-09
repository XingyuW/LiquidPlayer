import Foundation
import Testing
import UIKit
@testable import LiquidPlayer

/// Records what `PlayerController` asks of its engine, and lets a test send
/// engine events back. No media is played.
@MainActor
final class FakeEngine: PlaybackEngine {
    enum Call: Equatable {
        case load(URL)
        case play, pause, stop
        case seek(Double, precise: Bool)
        case seekPrecisely(Double)
        case setRate(Float, applyNow: Bool)
        case pictureInPicture(Bool)
        case selectTrack(String)
        case pictureInPictureSubtitles([SubtitleTrack.Source]?, delay: Double)
    }

    var onEvent: ((PlaybackEvent) -> Void)?
    var calls: [Call] = []
    var loadResult: Result<Double, Error> = .success(120)

    func load(_ url: URL) async throws -> Double {
        calls.append(.load(url))
        return try loadResult.get()
    }
    func play() { calls.append(.play) }
    func pause() { calls.append(.pause) }
    func seek(to seconds: Double, precise: Bool) { calls.append(.seek(seconds, precise: precise)) }
    func seekPrecisely(to seconds: Double) async { calls.append(.seekPrecisely(seconds)) }
    func setRate(_ rate: Float, applyNow: Bool) { calls.append(.setRate(rate, applyNow: applyNow)) }
    func stop() { calls.append(.stop) }
    func makeVideoView() -> UIView { UIView() }
    func updateVideoView(_ view: UIView, gravity: VideoGravity, size: CGSize) {}
    func setPictureInPicture(_ active: Bool) { calls.append(.pictureInPicture(active)) }
    func selectTrack(_ track: MediaTrack) { calls.append(.selectTrack(track.id)) }
    func drawSubtitlesInPictureInPicture(_ sources: [SubtitleTrack.Source]?, delay: Double) {
        calls.append(.pictureInPictureSubtitles(sources, delay: delay))
    }

    func send(_ event: PlaybackEvent) { onEvent?(event) }
}

@MainActor
@Suite("PlayerController")
struct PlayerControllerTests {
    let url = URL(filePath: "/tmp/clip.mp4")

    private func started(startAt: Double = 0, autoplay: Bool = true, duration: Double = 120) async
        -> (PlayerController, FakeEngine) {
        let engine = FakeEngine()
        engine.loadResult = .success(duration)
        let controller = PlayerController(url: url, startAt: startAt, engine: engine)
        await controller.start(autoplay: autoplay)?.value
        return (controller, engine)
    }

    // MARK: start

    @Test func startLoadsAndAutoplays() async {
        let (controller, engine) = await started()
        #expect(engine.calls == [.load(url), .play])
        #expect(controller.duration == 120)
        #expect(controller.isPlaying)
    }

    @Test func startWithoutAutoplayStaysPaused() async {
        let (controller, engine) = await started(autoplay: false)
        #expect(engine.calls == [.load(url)])
        #expect(!controller.isPlaying)
    }

    @Test func startTwiceDoesNothingTheSecondTime() async {
        let (controller, engine) = await started()
        #expect(controller.start() == nil)
        #expect(engine.calls.filter { $0 == .load(url) }.count == 1)
    }

    @Test("Resumes only strictly between 5 s and duration - 5 s", arguments: [
        (60.0, true), (5.01, true), (114.99, true),
        (0.0, false), (5.0, false), (115.0, false), (130.0, false),
    ])
    func resumeWindow(startAt: Double, seeks: Bool) async {
        let (controller, engine) = await started(startAt: startAt, autoplay: false, duration: 120)
        #expect(engine.calls.contains(.seekPrecisely(startAt)) == seeks)
        #expect(controller.currentTime == (seeks ? startAt : 0))
    }

    @Test func unsupportedFormatShowsFriendlyMessage() async {
        let engine = FakeEngine()
        engine.loadResult = .failure(PlaybackError.unsupportedFormat)
        let controller = PlayerController(url: url, startAt: 0, engine: engine)
        await controller.start()?.value
        #expect(controller.errorMessage == PlayerController.unsupportedFormatMessage)
        #expect(!controller.isPlaying)
        #expect(!engine.calls.contains(.play))
    }

    @Test func otherLoadErrorsShowTheirDescription() async {
        let engine = FakeEngine()
        engine.loadResult = .failure(CocoaError(.fileReadCorruptFile))
        let controller = PlayerController(url: url, startAt: 0, engine: engine)
        await controller.start()?.value
        #expect(controller.errorMessage == CocoaError(.fileReadCorruptFile).localizedDescription)
    }

    // MARK: fallback engine

    @Test func unsupportedFormatFallsBackToTheSecondEngine() async {
        let first = FakeEngine()
        first.loadResult = .failure(PlaybackError.unsupportedFormat)
        let second = FakeEngine()
        second.loadResult = .success(90)
        let controller = PlayerController(url: url, startAt: 0, engine: first, fallback: { second })
        await controller.start()?.value

        #expect(controller.engine === second)
        #expect(first.calls == [.load(url), .stop])
        #expect(first.onEvent == nil)              // the old engine can no longer update the controls
        #expect(second.calls == [.load(url), .play])
        #expect(controller.duration == 90)
        #expect(controller.errorMessage == nil)

        second.send(.tick(time: 3, isPlaying: true))
        #expect(controller.currentTime == 3)
    }

    @Test func fallbackThatAlsoFailsShowsTheMessage() async {
        let first = FakeEngine()
        first.loadResult = .failure(PlaybackError.unsupportedFormat)
        let second = FakeEngine()
        second.loadResult = .failure(PlaybackError.unsupportedFormat)
        let controller = PlayerController(url: url, startAt: 0, engine: first, fallback: { second })
        await controller.start()?.value

        #expect(controller.engine === second)
        #expect(controller.errorMessage == PlayerController.unsupportedFormatMessage)
        #expect(!second.calls.contains(.play))
    }

    @Test func otherErrorsDoNotTryTheFallback() async {
        let first = FakeEngine()
        first.loadResult = .failure(CocoaError(.fileReadNoPermission))
        var fallbackMade = false
        let controller = PlayerController(url: url, startAt: 0, engine: first, fallback: {
            fallbackMade = true
            return FakeEngine()
        })
        await controller.start()?.value

        #expect(!fallbackMade)
        #expect(controller.engine === first)
        #expect(controller.errorMessage == CocoaError(.fileReadNoPermission).localizedDescription)
    }

    @Test func resumePositionAppliesToTheFallbackEngine() async {
        let first = FakeEngine()
        first.loadResult = .failure(PlaybackError.unsupportedFormat)
        let second = FakeEngine()
        second.loadResult = .success(120)
        let controller = PlayerController(url: url, startAt: 60, engine: first, fallback: { second })
        await controller.start(autoplay: false)?.value

        #expect(second.calls == [.load(url), .seekPrecisely(60)])
        #expect(controller.currentTime == 60)
    }

    // MARK: transport

    @Test func playAtTheEndRestartsFromTheBeginning() async {
        let (controller, engine) = await started(autoplay: false, duration: 120)
        engine.send(.tick(time: 119.8, isPlaying: false))
        engine.calls.removeAll()
        controller.play()
        #expect(engine.calls == [.seek(0, precise: true), .play])
        #expect(controller.currentTime == 0)
    }

    @Test func playBeforeTheEndDoesNotSeek() async {
        let (controller, engine) = await started(autoplay: false, duration: 120)
        engine.send(.tick(time: 119.0, isPlaying: false))
        engine.calls.removeAll()
        controller.play()
        #expect(engine.calls == [.play])
    }

    @Test func togglePlayAlternates() async {
        let (controller, engine) = await started()
        engine.calls.removeAll()
        controller.togglePlay()
        controller.togglePlay()
        #expect(engine.calls == [.pause, .play])
        #expect(controller.isPlaying)
    }

    @Test("Skip is clamped to the media", arguments: [
        (50.0, 10.0, 60.0), (50.0, -10.0, 40.0), (5.0, -10.0, 0.0), (115.0, 10.0, 120.0),
    ])
    func skipClamps(from: Double, delta: Double, to: Double) async {
        let (controller, engine) = await started(autoplay: false, duration: 120)
        engine.send(.tick(time: from, isPlaying: false))
        engine.calls.removeAll()
        controller.skip(by: delta)
        #expect(controller.currentTime == to)
        #expect(engine.calls == [.seek(to, precise: true)])
    }

    @Test func rateAppliesImmediatelyOnlyWhilePlaying() async {
        let (controller, engine) = await started(autoplay: false)
        controller.setRate(1.5)
        controller.play()
        controller.setRate(2)
        #expect(engine.calls.contains(.setRate(1.5, applyNow: false)))
        #expect(engine.calls.contains(.setRate(2, applyNow: true)))
        #expect(controller.rate == 2)
    }

    // MARK: scrubbing and events

    @Test func scrubbingSeeksFastThenPreciselyAndIgnoresTicks() async {
        let (controller, engine) = await started(autoplay: false)
        engine.calls.removeAll()
        controller.beginScrubbing()
        controller.scrub(to: 42)
        engine.send(.tick(time: 10, isPlaying: true))       // stale tick while dragging
        #expect(controller.currentTime == 42)
        controller.endScrubbing()
        #expect(engine.calls == [.seek(42, precise: false), .seek(42, precise: true)])
        #expect(!controller.isScrubbing)
    }

    @Test func eventsUpdateState() async {
        let (controller, engine) = await started()
        engine.send(.tick(time: 12.5, isPlaying: true))
        #expect(controller.currentTime == 12.5)
        engine.send(.tick(time: .nan, isPlaying: true))
        #expect(controller.currentTime == 12.5)
        engine.send(.reachedEnd)
        #expect(!controller.isPlaying)
        engine.send(.failed(message: "Decoder error"))
        #expect(controller.errorMessage == "Decoder error")
    }

    @Test func lateDurationReplacesAnUnknownOne() async {
        let (controller, engine) = await started(duration: 0)
        #expect(controller.duration == 0)
        engine.send(.durationChanged(42))
        #expect(controller.duration == 42)
        engine.send(.durationChanged(.nan))
        engine.send(.durationChanged(0))
        #expect(controller.duration == 42)
    }

    @Test func stopStopsTheEngine() async {
        let (controller, engine) = await started()
        controller.stop()
        #expect(engine.calls.last == .stop)
        #expect(!controller.isPlaying)
    }
}
