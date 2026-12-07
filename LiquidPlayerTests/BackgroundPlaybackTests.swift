import AVFoundation
import Testing
import UIKit
@testable import LiquidPlayer

@MainActor
@Suite("Background playback")
struct BackgroundPlaybackTests {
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
