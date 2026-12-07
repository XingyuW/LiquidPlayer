import AVFoundation
import MediaPlayer
import Testing
import UIKit
@testable import LiquidPlayer

@MainActor
@Suite("Background playback and Now Playing")
struct BackgroundPlaybackTests {
    @Test func nowPlayingInfoWhilePlaying() {
        let info = NowPlayingSession.info(title: "Clip", duration: 120, elapsed: 30, rate: 1.5, isPlaying: true)
        #expect(info[MPMediaItemPropertyTitle] as? String == "Clip")
        #expect(info[MPMediaItemPropertyPlaybackDuration] as? Double == 120)
        #expect(info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 30)
        #expect(info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 1.5)
        #expect(info[MPNowPlayingInfoPropertyDefaultPlaybackRate] as? Double == 1.5)
        #expect(info[MPNowPlayingInfoPropertyMediaType] as? UInt == MPNowPlayingInfoMediaType.video.rawValue)
    }

    /// Paused: rate 0, so the Lock Screen does not move the position on.
    /// An unknown length is left out rather than shown as 0:00.
    @Test func nowPlayingInfoWhilePausedWithUnknownLength() {
        let info = NowPlayingSession.info(title: "Clip", duration: 0, elapsed: .nan, rate: 1, isPlaying: false)
        #expect(info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 0)
        #expect(info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 0)
        #expect(info[MPMediaItemPropertyPlaybackDuration] == nil)
    }

    @Test("Seeking from the Lock Screen is clamped to the video", arguments: [
        (45.0, 45.0), (-10.0, 0.0), (500.0, 120.0),
    ])
    func seekIsClamped(target: Double, expected: Double) async {
        let engine = FakeEngine()
        let controller = PlayerController(url: URL(filePath: "/tmp/clip.mp4"), startAt: 0, engine: engine)
        await controller.start(autoplay: false)?.value
        controller.seek(to: target)
        #expect(controller.currentTime == expected)
        #expect(engine.calls.last == .seek(expected, precise: true))
    }

    /// iOS pauses a player that draws into a layer once the app is in the
    /// background, so the engine takes the player off the layer there.
    @Test func backgroundDetachesThePlayerFromTheLayer() throws {
        let engine = AVFoundationEngine()
        let view = try #require(engine.makeVideoView() as? PlayerLayerView)
        #expect(view.playerLayer.player === engine.player)

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        #expect(view.playerLayer.player == nil)
        #expect(!engine.isVideoAttached)

        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        #expect(view.playerLayer.player === engine.player)
        engine.stop()
    }

    @Test func appDeclaresBackgroundAudio() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        #expect(modes?.contains("audio") == true)
    }
}
