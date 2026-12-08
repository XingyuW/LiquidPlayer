import Foundation
import MediaPlayer

/// Shows the open video on the Lock Screen, in Control Center and on
/// connected headphones and cars, and routes their play, pause, skip and
/// seek commands to the player. One session lives as long as the player.
@MainActor
final class NowPlayingSession {
    private let controller: PlayerController
    private let title: String
    private var targets: [(MPRemoteCommand, Any)] = []

    /// `onNext` and `onPrevious` move through the playlist; without them the
    /// track buttons are turned off.
    init(controller: PlayerController, title: String, skipBackward: Double = 10, skipForward: Double = 10,
         onNext: (() -> Void)? = nil, onPrevious: (() -> Void)? = nil) {
        self.controller = controller
        self.title = title

        let center = MPRemoteCommandCenter.shared()
        add(center.playCommand) { $0.play() }
        add(center.pauseCommand) { $0.pause() }
        add(center.togglePlayPauseCommand) { $0.togglePlay() }
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: skipForward)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: skipBackward)]
        add(center.skipForwardCommand) { $0.skip(by: skipForward) }
        add(center.skipBackwardCommand) { $0.skip(by: -skipBackward) }
        center.nextTrackCommand.isEnabled = onNext != nil
        center.previousTrackCommand.isEnabled = onPrevious != nil
        if let onNext { add(center.nextTrackCommand) { _ in onNext() } }
        if let onPrevious { add(center.previousTrackCommand) { _ in onPrevious() } }
        let seek = center.changePlaybackPositionCommand
        seek.isEnabled = true
        targets.append((seek, seek.addTarget { [weak controller] event in
            guard let controller, let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            MainActor.assumeIsolated { controller.seek(to: event.positionTime) }
            return .success
        }))
        update()
    }

    private func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (PlayerController) -> Void) {
        command.isEnabled = true
        let target = command.addTarget { [weak controller] _ in
            guard let controller else { return .noActionableNowPlayingItem }
            MainActor.assumeIsolated { action(controller) }
            return .success
        }
        targets.append((command, target))
    }

    /// Publishes the current position, length and rate. The system moves the
    /// shown position on by itself from the rate, so this only needs calling
    /// when they change, not on every tick.
    func update() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = Self.info(
            title: title,
            duration: controller.duration,
            elapsed: controller.currentTime,
            rate: controller.rate,
            isPlaying: controller.isPlaying
        )
        MPNowPlayingInfoCenter.default().playbackState = controller.isPlaying ? .playing : .paused
    }

    /// Removes the commands and clears the Now Playing information.
    func end() {
        for (command, target) in targets { command.removeTarget(target) }
        targets.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    nonisolated static func info(title: String, duration: Double, elapsed: Double,
                                 rate: Float, isPlaying: Bool) -> [String: Any] {
        // Typed first: inside an `Any` literal, `c ? x : 0` stores an Int 0.
        let shownElapsed: Double = elapsed.isFinite ? max(elapsed, 0) : 0
        let shownRate: Double = isPlaying ? Double(rate) : 0
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: shownElapsed,
            MPNowPlayingInfoPropertyPlaybackRate: shownRate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
        ]
        if duration.isFinite, duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        return info
    }
}
