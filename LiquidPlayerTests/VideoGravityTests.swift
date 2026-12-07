import AVFoundation
import Testing
import UIKit
@testable import LiquidPlayer

/// How each engine draws the picture into its view for Fit, Fill and Stretch.
@MainActor
@Suite("Video gravity")
struct VideoGravityTests {
    @Test("AVFoundation maps each gravity to the player layer", arguments: [
        (VideoGravity.fit, AVLayerVideoGravity.resizeAspect),
        (.fill, .resizeAspectFill),
        (.stretch, .resize),
    ])
    func avFoundation(gravity: VideoGravity, expected: AVLayerVideoGravity) throws {
        let engine = AVFoundationEngine()
        let view = try #require(engine.makeVideoView() as? PlayerLayerView)
        engine.updateVideoView(view, gravity: gravity, size: CGSize(width: 400, height: 300))
        #expect(view.playerLayer.videoGravity == expected)
    }

    /// libVLC has no stretch mode, so Stretch tells it the picture has the
    /// view's shape, using the size the player lays the view out at.
    @Test func vlcStretchUsesTheLaidOutShape() {
        let engine = VLCKitEngine()
        let view = engine.makeVideoView()

        engine.updateVideoView(view, gravity: .stretch, size: CGSize(width: 400, height: 300))
        #expect(engine.videoAspectRatio == "400:300")

        engine.updateVideoView(view, gravity: .stretch, size: CGSize(width: 1032, height: 580.5))
        #expect(engine.videoAspectRatio == "1032:581")

        engine.updateVideoView(view, gravity: .fit, size: CGSize(width: 1032, height: 1376))
        #expect(engine.videoAspectRatio == nil)
        engine.updateVideoView(view, gravity: .fill, size: CGSize(width: 1032, height: 1376))
        #expect(engine.videoAspectRatio == nil)
        // An unknown size cannot be stretched to.
        engine.updateVideoView(view, gravity: .stretch, size: .zero)
        #expect(engine.videoAspectRatio == nil)

        engine.stop()
    }
}
