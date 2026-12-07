import Foundation
import UIKit

/// The media operations the player needs, so `PlayerController` can drive
/// more than one playback backend (AVFoundation today; VLCKit for formats
/// AVFoundation cannot open). Everything the controls show, and the rules
/// for resuming, skipping and scrubbing, stay in `PlayerController`.
@MainActor
protocol PlaybackEngine: AnyObject {
    /// Called on the main actor as playback progresses.
    var onEvent: ((PlaybackEvent) -> Void)? { get set }

    /// Opens the media and returns its duration in seconds (0 if unknown).
    /// Throws `PlaybackError.unsupportedFormat` when the engine cannot play it.
    func load(_ url: URL) async throws -> Double

    func play()
    func pause()

    /// Starts a seek without waiting. `precise` trades speed for accuracy.
    func seek(to seconds: Double, precise: Bool)

    /// Seeks exactly and returns once the seek has finished.
    func seekPrecisely(to seconds: Double) async

    /// Sets the speed used by `play()`; `applyNow` also changes the speed of
    /// playback that is already running.
    func setRate(_ rate: Float, applyNow: Bool)

    /// Stops playback and releases the media.
    func stop()

    /// The view the video is drawn into.
    func makeVideoView() -> UIView

    /// Switches `view` (from `makeVideoView()`) between fitting the whole
    /// picture and filling the view.
    func updateVideoView(_ view: UIView, fill: Bool)
}

enum PlaybackEvent: Equatable {
    /// Periodic update with the playhead position and whether time is advancing.
    case tick(time: Double, isPlaying: Bool)
    /// The length became known (or changed) after `load` returned.
    case durationChanged(Double)
    case reachedEnd
    case failed(message: String)
}

enum PlaybackError: Error, Equatable {
    case unsupportedFormat
}
