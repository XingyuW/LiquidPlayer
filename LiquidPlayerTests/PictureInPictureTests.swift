import AVKit
import Testing
import UIKit
@testable import LiquidPlayer

@MainActor
@Suite("Picture in Picture")
struct PictureInPictureTests {
    private func started() async -> (PlayerController, FakeEngine) {
        let engine = FakeEngine()
        let controller = PlayerController(url: URL(filePath: "/tmp/clip.mp4"), startAt: 0, engine: engine)
        await controller.start(autoplay: false)?.value
        return (controller, engine)
    }

    @Test func unavailableUntilTheEngineSaysSo() async {
        let (controller, _) = await started()
        #expect(!controller.canPictureInPicture)
        #expect(!controller.isPictureInPictureActive)
    }

    @Test func toggleStartsAndStopsThroughTheEngine() async {
        let (controller, engine) = await started()
        engine.send(.pictureInPicture(possible: true, active: false))
        #expect(controller.canPictureInPicture)

        controller.togglePictureInPicture()
        #expect(engine.calls.last == .pictureInPicture(true))

        engine.send(.pictureInPicture(possible: true, active: true))
        #expect(controller.isPictureInPictureActive)
        controller.togglePictureInPicture()
        #expect(engine.calls.last == .pictureInPicture(false))

        engine.send(.pictureInPicture(possible: true, active: false))
        #expect(!controller.isPictureInPictureActive)
    }

    /// Picture in Picture draws from the player layer, so going to the Home
    /// Screen must not take the player off it while it shows. Runs where the
    /// system offers Picture in Picture: the iPad simulator does, the iPhone
    /// simulator does not (iPhones themselves do).
    @Test(.enabled(if: AVPictureInPictureController.isPictureInPictureSupported(),
                   "Picture in Picture is not supported on this device"))
    func backgroundKeepsTheLayerWhilePictureInPictureShows() throws {
        let engine = AVFoundationEngine()
        let view = try #require(engine.makeVideoView() as? PlayerLayerView)
        let pictureInPicture = try #require(engine.pictureInPicture)

        var reported: [PlaybackEvent] = []
        engine.onEvent = { reported.append($0) }
        pictureInPicture.setActive(true)
        #expect(reported.last == .pictureInPicture(possible: pictureInPicture.isPossible, active: true))

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        #expect(view.playerLayer.player === engine.player)

        pictureInPicture.setActive(false)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        #expect(view.playerLayer.player == nil)
        engine.stop()
    }
}
