import Foundation
import Testing
@testable import LiquidPlayer

/// Both engines make seek preview frames from a generated 16:9 clip.
@MainActor
@Suite("Seek preview frames", .serialized)
struct EnginePreviewTests {
    private func makeClip(seconds: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "EnginePreviewTests-\(UUID().uuidString).mp4")
        try DebugTestHooks.writeVideo(to: url, seconds: seconds, type: .mp4, seed: 0)
        return url
    }

    @Test func avFoundationMakesAFrameNoWiderThanAskedFor() async throws {
        let url = try makeClip(seconds: 10)
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = AVFoundationEngine()
        _ = try await engine.load(url)

        let image = try #require(await engine.previewImage(at: 5, width: 160))
        #expect(image.width <= 160)
        #expect(image.width > image.height, "a 16:9 clip gave \(image.width)×\(image.height)")
        engine.stop()
    }

    @Test func avFoundationHasNoFrameBeforeAVideoIsLoaded() async {
        #expect(await AVFoundationEngine().previewImage(at: 5, width: 160) == nil)
    }

    @Test func vlcMakesAFrameInTheVideosShape() async throws {
        let url = try makeClip(seconds: 10)
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = VLCKitEngine()
        _ = engine.makeVideoView()
        var playing = false
        engine.onEvent = { if case let .tick(time, isPlaying) = $0, isPlaying, time > 0.5 { playing = true } }
        _ = try await engine.load(url)
        engine.play()
        let deadline = ContinuousClock.now + .seconds(8)
        while !playing, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        try #require(playing)

        let image = try #require(await engine.previewImage(at: 5, width: 160))
        #expect(image.width == 160, "width \(image.width)")
        #expect(abs(Double(image.height) - 90) <= 2, "height \(image.height)")
        engine.stop()
    }

    @Test func vlcHasNoFrameBeforeAVideoIsLoaded() async {
        #expect(await VLCKitEngine().previewImage(at: 5, width: 160) == nil)
    }
}
