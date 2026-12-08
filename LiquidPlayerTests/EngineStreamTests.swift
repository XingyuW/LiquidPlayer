import Foundation
import Testing
@testable import LiquidPlayer

/// Both engines playing `DebugHLSServer`'s HLS stream (640×360 and
/// 320×180 variants, 12 s) from 127.0.0.1.
@MainActor
@Suite("Network streams", .serialized)
struct EngineStreamTests {
    private func wait(_ seconds: Double = 10, until done: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
        while !done(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(100)) }
        return done()
    }

    @Test func avFoundationPlaysHLSAndLimitsItsQuality() async throws {
        let server = try await DebugHLSServer.start()
        defer { server.stop() }
        let controller = PlayerController(url: server.masterURL, startAt: 0)
        #expect(controller.engine is AVFoundationEngine)
        await controller.start(autoplay: true)?.value
        defer { controller.stop() }

        #expect(controller.errorMessage == nil)
        #expect(abs(controller.duration - 12) < 0.6, "duration \(controller.duration)")
        #expect(controller.qualities.map(\.title) == ["360p", "180p"])
        #expect(controller.quality == nil, "Auto to begin with")
        #expect(await wait { controller.currentTime > 0.5 }, "the stream did not play")
        #expect(await wait { controller.playingHeight != nil })

        // Limited to 180p, AVPlayer switches to that variant.
        controller.setQuality(controller.qualities[1])
        #expect(await wait(12) { controller.playingHeight == 180 }, "playing \(controller.playingHeight ?? 0)p")
        #expect(server.requests.contains { $0.hasPrefix("v180/segment") })

        // Screenshots of a stream come from its decoded frames.
        let frame = try #require(await controller.engine.currentFrame(withSubtitles: false))
        #expect(frame.height == 180)
    }

    @Test func vlcPlaysStreamsItOpensFromTheNetwork() async throws {
        let server = try await DebugHLSServer.start()
        defer { server.stop() }
        let engine = VLCKitEngine()
        _ = engine.makeVideoView()
        var times: [Double] = []
        var duration = 0.0
        engine.onEvent = { event in
            switch event {
            case let .tick(time, _): times.append(time)
            case let .durationChanged(value): duration = value
            default: break
            }
        }
        _ = try await engine.load(server.masterURL)
        engine.play()
        defer { engine.stop() }
        #expect(await wait(12) { (times.last ?? 0) > 1 }, "libVLC did not play the stream (at \(times.last ?? 0) s)")
        #expect(abs(duration - 12) < 1, "duration \(duration)")
        #expect(server.requests.contains("master.m3u8"))
        #expect(!engine.canLimitQuality)
    }
}
