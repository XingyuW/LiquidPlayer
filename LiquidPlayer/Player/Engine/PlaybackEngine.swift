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

    /// Draws the subtitles in `burnIn` into the video's frames, so Picture
    /// in Picture (which shows only the video) shows them; nil stops. Before
    /// the first frame with them, `prepare` is called with the frames' size
    /// in pixels, to fill `burnIn` for it. Engines that cannot do nothing.
    func burnSubtitles(_ burnIn: SubtitleBurnIn?, prepare: @escaping @MainActor (CGSize) -> Void)

    /// While Picture in Picture shows, the engine draws the subtitles the
    /// player draws otherwise (its window shows only what the engine draws):
    /// its own tracks by id and subtitle files, with `delay` (seconds). Nil
    /// goes back to the tracks asked for with `showSubtitles`. Engines that
    /// cannot do nothing.
    func drawSubtitlesInPictureInPicture(_ sources: [SubtitleTrack.Source]?, delay: Double)

    /// A frame at `seconds`, at most `width` pixels wide, for the preview
    /// shown while dragging the scrubber. Nil if the engine cannot make one.
    func previewImage(at seconds: Double, width: CGFloat) async -> CGImage?

    /// Plays `track` (one from `.tracksChanged`) instead of the other
    /// tracks of its kind.
    func selectTrack(_ track: MediaTrack)

    // MARK: Subtitles

    /// Every cue of an embedded text subtitle track, for the player to draw.
    /// Nil when only the engine can read the track, which it then draws
    /// itself when asked with `showSubtitles`.
    func subtitleCues(for track: MediaTrack) async -> [SubtitleCue]?

    /// Draws these subtitle tracks itself (none for an empty list), the
    /// first as the main subtitles and a second one as secondary subtitles.
    func showSubtitles(_ tracks: [MediaTrack])

    /// Shows the subtitles the engine draws `seconds` late (negative: early).
    func setSubtitleDelay(_ seconds: Double)

    /// The size of the subtitles the engine draws, 1 being its default.
    func setSubtitleScale(_ scale: Double)

    /// Adds a picture-based subtitle file (PGS, VobSub). Its track is then
    /// reported with the media's own. False when the engine cannot show it.
    func addSubtitleFile(_ url: URL) -> Bool

    /// The frame showing now, at the video's size. With `withSubtitles`,
    /// the subtitles the engine draws itself are in it when the engine
    /// can include them.
    func currentFrame(withSubtitles: Bool) async -> CGImage?

    // MARK: Streams

    /// Whether `limitQuality` has any effect (adaptive streams in AVPlayer).
    var canLimitQuality: Bool { get }

    /// Plays a stream's variants up to `quality` only; nil lets the engine
    /// choose from all of them.
    func limitQuality(_ quality: StreamQuality?)

    /// The size of the picture being decoded: for a stream, the variant
    /// playing now. Nil until known.
    var playingVideoSize: CGSize? { get }
}

extension PlaybackEngine {
    func setPictureInPicture(_ active: Bool) {}
    func burnSubtitles(_ burnIn: SubtitleBurnIn?, prepare: @escaping @MainActor (CGSize) -> Void) {}
    func drawSubtitlesInPictureInPicture(_ sources: [SubtitleTrack.Source]?, delay: Double) {}
    func previewImage(at seconds: Double, width: CGFloat) async -> CGImage? { nil }
    func selectTrack(_ track: MediaTrack) {}
    func subtitleCues(for track: MediaTrack) async -> [SubtitleCue]? { nil }
    func showSubtitles(_ tracks: [MediaTrack]) {}
    func setSubtitleDelay(_ seconds: Double) {}
    func setSubtitleScale(_ scale: Double) {}
    func addSubtitleFile(_ url: URL) -> Bool { false }
    func currentFrame(withSubtitles: Bool) async -> CGImage? { nil }
    var canLimitQuality: Bool { false }
    func limitQuality(_ quality: StreamQuality?) {}
    var playingVideoSize: CGSize? { nil }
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
    /// The media's audio, video and subtitle tracks, once the engine has
    /// read them, with the ones playing selected.
    case tracksChanged([MediaTrack])
    /// The video went to, or came back from, an AirPlay receiver or an
    /// external display.
    case externalPlaybackChanged(Bool)
}

enum PlaybackError: Error, Equatable {
    case unsupportedFormat
}
