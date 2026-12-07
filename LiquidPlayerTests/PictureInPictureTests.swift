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
}
