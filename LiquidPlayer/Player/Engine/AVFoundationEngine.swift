import AVFoundation
import UIKit

/// Plays media with AVPlayer. This is the code that used to live directly
/// in `PlayerController`, moved here unchanged in behaviour.
@MainActor
final class AVFoundationEngine: PlaybackEngine {
    let player = AVPlayer()
    var onEvent: ((PlaybackEvent) -> Void)?

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    func load(_ url: URL) async throws -> Double {
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 4),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEvent?(.reachedEnd) }
        }

        let (length, playable) = try await item.asset.load(.duration, .isPlayable)
        guard playable else { throw PlaybackError.unsupportedFormat }
        return length.seconds.isFinite ? length.seconds : 0
    }

    func play() {
        player.play()          // plays at `defaultRate`
    }

    func pause() {
        player.pause()
    }

    func seek(to seconds: Double, precise: Bool) {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        if precise {
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            player.seek(to: time)
        }
    }

    func seekPrecisely(to seconds: Double) async {
        _ = await player.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    func setRate(_ rate: Float, applyNow: Bool) {
        player.defaultRate = rate
        if applyNow { player.rate = rate }
    }

    func stop() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        player.replaceCurrentItem(with: nil)
    }

    func makeVideoView() -> UIView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        return view
    }

    func updateVideoView(_ view: UIView, gravity: VideoGravity, size: CGSize) {
        (view as? PlayerLayerView)?.playerLayer.videoGravity = switch gravity {
        case .fit: .resizeAspect
        case .fill: .resizeAspectFill
        case .stretch: .resize
        }
    }

    private func tick(_ time: CMTime) {
        let seconds = time.seconds
        onEvent?(.tick(time: seconds, isPlaying: player.timeControlStatus != .paused))
        if let item = player.currentItem, item.status == .failed {
            onEvent?(.failed(message: item.error?.localizedDescription ?? "Playback failed."))
        }
    }
}

/// A view whose backing layer is an AVPlayerLayer.
final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
