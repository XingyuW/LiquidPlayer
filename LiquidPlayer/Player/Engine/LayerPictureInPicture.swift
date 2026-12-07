import AVKit

/// Picture in Picture for an `AVPlayerLayer`. Reports whether it can start
/// and whether it is showing, and starts by itself when the app goes to the
/// Home Screen while the video plays.
@MainActor
final class LayerPictureInPicture: NSObject, AVPictureInPictureControllerDelegate {
    /// Called with (possible, active) whenever either changes.
    var onChange: ((Bool, Bool) -> Void)?

    /// True from the moment Picture in Picture begins to start until it has
    /// stopped, so the video stays on its layer throughout.
    private(set) var isActive = false
    var isPossible: Bool { controller.isPictureInPicturePossible }

    private let controller: AVPictureInPictureController
    private var possibleObservation: NSKeyValueObservation?

    /// Nil where the device has no Picture in Picture.
    init?(layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return nil }
        controller = AVPictureInPictureController(contentSource: .init(playerLayer: layer))
        super.init()
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        possibleObservation = controller.observe(\.isPictureInPicturePossible) { [weak self] _, _ in
            DispatchQueue.main.async { self?.report() }
        }
    }

    func start() { controller.startPictureInPicture() }
    func stop() { controller.stopPictureInPicture() }

    private func report() { onChange?(isPossible, isActive) }

    /// Called by the delegate methods below (and by tests).
    func setActive(_ active: Bool) {
        isActive = active
        report()
    }

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated { setActive(true) }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated { setActive(false) }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: any Error) {
        MainActor.assumeIsolated { setActive(false) }
    }

    /// The player stays open underneath while Picture in Picture shows, so
    /// there is nothing to restore.
    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}
