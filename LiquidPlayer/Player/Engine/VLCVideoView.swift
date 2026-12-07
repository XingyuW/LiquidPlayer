import UIKit
import VLCKit

/// The view libVLC draws into. Because it conforms to
/// `VLCPictureInPictureDrawable`, libVLC draws through a layer that Picture in
/// Picture can take over, and hands back a controller to start and stop it
/// once its video output is ready.
final class VLCVideoView: UIView, VLCPictureInPictureDrawable {
    /// Called on the main thread with (possible, active).
    var onPictureInPictureChange: ((Bool, Bool) -> Void)?
    private(set) var isPictureInPictureActive = false

    private let playback: VLCPictureInPicturePlayback
    private var pipWindow: (any VLCPictureInPictureWindowControlling)?

    init(player: VLCMediaPlayer) {
        playback = VLCPictureInPicturePlayback(player: player)
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setPictureInPicture(_ active: Bool) {
        if active { pipWindow?.startPictureInPicture() } else { pipWindow?.stopPictureInPicture() }
    }

    /// Tells Picture in Picture to read the position and play state again.
    func playbackStateChanged() {
        pipWindow?.invalidatePlaybackState()
    }

    // MARK: VLCPictureInPictureDrawable (called by libVLC, possibly off the main thread)

    nonisolated func mediaController() -> any VLCPictureInPictureMediaControlling {
        MainActor.assumeIsolated { playback }
    }

    nonisolated func pictureInPictureReady() -> (((any VLCPictureInPictureWindowControlling)?) -> Void)? {
        { [weak self] window in
            nonisolated(unsafe) let window = window
            DispatchQueue.main.async {
                guard let self, let window else { return }
                self.pipWindow = window
                window.stateChangeEventHandler = { [weak self] started in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.isPictureInPictureActive = started
                        self.report()
                    }
                }
                self.report()
            }
        }
    }

    private func report() {
        onPictureInPictureChange?(pipWindow != nil, isPictureInPictureActive)
    }
}

/// What the Picture in Picture window reads and controls: libVLC's player,
/// in the milliseconds the protocol uses.
final class VLCPictureInPicturePlayback: NSObject, VLCPictureInPictureMediaControlling, @unchecked Sendable {
    private weak var player: VLCMediaPlayer?

    init(player: VLCMediaPlayer) { self.player = player }

    func play() { player?.play() }
    func pause() { player?.pause() }

    func seek(by offset: Int64, completion: @escaping () -> Void) {
        guard let player, player.jump(withOffset: Int32(clamping: offset), completion: completion) else {
            completion()
            return
        }
    }

    func mediaLength() -> Int64 { Int64(player?.media?.length.intValue ?? 0) }
    func mediaTime() -> Int64 { Int64(player?.time.intValue ?? 0) }
    func isMediaSeekable() -> Bool { player?.isSeekable ?? false }
    func isMediaPlaying() -> Bool { player?.isPlaying ?? false }
}
