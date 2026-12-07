import Foundation
import Testing
@testable import LiquidPlayer

/// Runs the real VLCKit engine on files written for the test. VLC plays MP4
/// as well, so a generated H.264 clip is enough to check loading, duration,
/// playback progress and seeking without keeping any media in the repository.
@MainActor
@Suite("VLCKitEngine", .serialized)
struct VLCKitEngineTests {
    private func temporaryFile(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "VLCKitEngineTests-\(UUID().uuidString)", directoryHint: .isDirectory)
            .appending(path: name)
    }

    private func makeClip(seconds: Int) throws -> URL {
        let url = temporaryFile("clip.mp4")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try DebugTestHooks.writeVideo(to: url, seconds: seconds, type: .mp4, seed: 0)
        return url
    }

    /// Waits up to `timeout` for `condition`, letting the main run loop turn.
    private func wait(_ timeout: Duration, until condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    @Test func loadsAGeneratedClipAndReportsItsDuration() async throws {
        let url = try makeClip(seconds: 6)
        let engine = VLCKitEngine()
        let duration = try await engine.load(url)
        #expect(abs(duration - 6) < 0.5, "duration was \(duration)")
        engine.stop()
    }

    @Test func playsAndReportsProgress() async throws {
        let url = try makeClip(seconds: 6)
        let engine = VLCKitEngine()
        _ = engine.makeVideoView()
        var ticks: [(Double, Bool)] = []
        engine.onEvent = { if case let .tick(time, playing) = $0 { ticks.append((time, playing)) } }

        _ = try await engine.load(url)
        engine.play()
        let advanced = await wait(.seconds(8)) { ticks.contains { $0.0 >= 1 && $0.1 } }
        #expect(advanced, "last ticks: \(ticks.suffix(3))")
        engine.stop()
    }

    @Test func startsAtAResumePositionRequestedBeforePlaying() async throws {
        let url = try makeClip(seconds: 10)
        let engine = VLCKitEngine()
        _ = engine.makeVideoView()
        var firstPlaying: Double?
        engine.onEvent = {
            if case let .tick(time, true) = $0, time > 0, firstPlaying == nil { firstPlaying = time }
        }

        _ = try await engine.load(url)
        await engine.seekPrecisely(to: 6)
        engine.play()
        // The first time reported while playing must already be at the resume
        // position, not a few seconds into the clip on the way there.
        #expect(await wait(.seconds(4)) { firstPlaying != nil })
        let first = try #require(firstPlaying)
        #expect(first >= 5.5 && first < 7.5, "first playing tick at \(first) s")
        engine.stop()
    }

    @Test func seeksWhilePlaying() async throws {
        let url = try makeClip(seconds: 10)
        let engine = VLCKitEngine()
        _ = engine.makeVideoView()
        var times: [Double] = []
        engine.onEvent = { if case let .tick(time, true) = $0 { times.append(time) } }

        _ = try await engine.load(url)
        engine.play()
        #expect(await wait(.seconds(4)) { times.contains { $0 > 0.3 } })
        engine.seek(to: 7, precise: true)
        times.removeAll()
        // Within a second the reported time is past the target, which playing
        // from where it was could not reach.
        let landed = await wait(.seconds(2)) { times.contains { $0 >= 7 } }
        #expect(landed, "times after seeking: \(times)")
        #expect(times.allSatisfy { $0 >= 6.5 }, "times after seeking: \(times)")
        engine.stop()
    }

    @Test func reportsTheEnd() async throws {
        let url = try makeClip(seconds: 2)
        let engine = VLCKitEngine()
        _ = engine.makeVideoView()
        var ended = false
        engine.onEvent = { if $0 == .reachedEnd { ended = true } }

        _ = try await engine.load(url)
        engine.play()
        #expect(await wait(.seconds(10)) { ended })
        engine.stop()
    }

    /// What `PlayerController.play()` does after the end: seek to 0, then play.
    @Test func playsAgainAfterTheEnd() async throws {
        let url = try makeClip(seconds: 2)
        let engine = VLCKitEngine()
        _ = engine.makeVideoView()
        var ended = 0
        var playingTimes: [Double] = []
        engine.onEvent = {
            switch $0 {
            case .reachedEnd: ended += 1
            case let .tick(time, true): playingTimes.append(time)
            default: break
            }
        }

        _ = try await engine.load(url)
        engine.play()
        #expect(await wait(.seconds(10)) { ended == 1 })

        playingTimes.removeAll()
        engine.seek(to: 0, precise: true)
        engine.play()
        #expect(await wait(.seconds(4)) { playingTimes.contains { $0 > 0.2 && $0 < 1.5 } },
                "times after replay: \(playingTimes)")
        #expect(await wait(.seconds(10)) { ended == 2 })
        engine.stop()
    }

    @Test("libVLC's parser time-out is given in microseconds", arguments: [
        (Duration.seconds(3), Int32(3_000_000)),
        (.seconds(2), 2_000_000),
        (.milliseconds(1), 1_000),
        (.microseconds(1), 1),
        (.zero, 1),                      // 0 would mean no time-out at all
        (.seconds(100_000), Int32.max),
    ])
    func parserTimeout(timeout: Duration, expected: Int32) {
        #expect(VLCParseRequest.libVLCTimeout(timeout) == expected)
    }

    /// The seeded `Unsupported Clip.avi`: in the app libVLC's parser timed
    /// out on it instead of rejecting it, the engine played it, and the stop
    /// that followed was reported as the end of the media, so no error was
    /// shown. The shortest parse time-out forces that path here every time.
    @Test func textFileThatTimesOutInParsingReportsAFailureWhenPlayed() async throws {
        let url = temporaryFile("Unsupported Clip.avi")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("This is not a video file.".utf8).write(to: url)

        let engine = VLCKitEngine(parseTimeout: .microseconds(1))
        _ = engine.makeVideoView()
        var failed = false
        var ended = false
        engine.onEvent = {
            switch $0 {
            case .failed: failed = true
            case .reachedEnd: ended = true
            default: break
            }
        }
        _ = try await engine.load(url)
        engine.play()
        #expect(await wait(.seconds(6)) { failed || ended })
        #expect(failed)
        #expect(!ended)
        engine.stop()
    }

    @Test func rejectsAFileThatIsNotMedia() async throws {
        let url = temporaryFile("Broken Clip.mkv")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("This is not a video file.".utf8).write(to: url)

        let engine = VLCKitEngine()
        await #expect(throws: PlaybackError.unsupportedFormat) {
            _ = try await engine.load(url)
        }
    }
}
