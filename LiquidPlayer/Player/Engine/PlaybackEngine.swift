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

    /// Sets how the picture is drawn into `view` (from `makeVideoView()`),
    /// whose laid-out size is `size`.
    func updateVideoView(_ view: UIView, gravity: VideoGravity, size: CGSize)

    /// Starts or stops Picture in Picture. Engines that support it say when
    /// it is possible, and when it starts and stops, with `.pictureInPicture`.
    func setPictureInPicture(_ active: Bool)

    /// A frame at `seconds`, at most `width` pixels wide, for the preview
    /// shown while dragging the scrubber. Nil if the engine cannot make one.
    func previewImage(at seconds: Double, width: CGFloat) async -> CGImage?

    /// Plays `track` (one from `.tracksChanged`) instead of the other
    /// tracks of its kind.
    func selectTrack(_ track: MediaTrack)
}

extension PlaybackEngine {
    func setPictureInPicture(_ active: Bool) {}
    func previewImage(at seconds: Double, width: CGFloat) async -> CGImage? { nil }
    func selectTrack(_ track: MediaTrack) {}
}

/// How an engine draws the picture into its video view.
enum VideoGravity: Equatable {
    /// The whole picture, at its own shape, with bars where it does not fill the view.
    case fit
    /// The picture at its own shape, cropped to fill the view.
    case fill
    /// The picture stretched to the view's shape. The player uses this both
    /// for Stretch and for a forced aspect ratio, after sizing the view to it.
    case stretch
}

enum PlaybackEvent: Equatable {
    /// Periodic update with the playhead position and whether time is advancing.
    case tick(time: Double, isPlaying: Bool)
    /// The length became known (or changed) after `load` returned.
    case durationChanged(Double)
    case reachedEnd
    case failed(message: String)
    /// Whether Picture in Picture can start now, and whether it is showing
    /// (or starting).
    case pictureInPicture(possible: Bool, active: Bool)
    /// The file's chapters, once the engine has read them. Not sent for a
    /// file without chapters.
    case chaptersChanged([Chapter])
    /// The media's audio and video tracks, once the engine has read them,
    /// with the ones playing selected.
    case tracksChanged([MediaTrack])
}

enum PlaybackError: Error, Equatable {
    case unsupportedFormat
}
