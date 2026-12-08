import UIKit
import VLCKit

/// Plays media with VLCKit (libVLC), for containers and codecs AVFoundation
/// cannot open: MKV, AVI, WebM, WMV, FLV, MPEG-TS and the rest.
///
/// VLCKit reports events on its own threads, so this engine does not rely on
/// its delegate. A main-thread timer reads the player four times a second,
/// the same rate the AVFoundation engine reports at, and turns what it sees
/// into `PlaybackEvent`s.
@MainActor
final class VLCKitEngine: PlaybackEngine {
    var onEvent: ((PlaybackEvent) -> Void)?

    private let player = VLCMediaPlayer()
    private var media: VLCMedia?
    private var url: URL?
    private weak var videoView: VLCVideoView?
    private var timer: Timer?
    private var duration: Double = 0

    /// True once `play()` has started the media at least once.
    private var hasStarted = false
    /// A seek asked for while nothing is playing; applied when playback runs.
    private var pendingSeek: Double?
    private var lastState: VLCMediaPlayerState = .nothingSpecial
    /// True once libVLC has found an audio or video track, so a stop means
    /// the end of the media rather than a file it could not decode.
    private var hasMediaTracks = false
    /// libVLC lists chapters only once the media is open; it is asked on
    /// each poll until it has, for the first few seconds.
    private var chapterPollsLeft = 20

    /// How long to wait for VLC to read the file's tracks and length before
    /// letting playback decide.
    private let parseTimeout: Duration

    init(parseTimeout: Duration = .seconds(2)) {
        self.parseTimeout = parseTimeout
    }

    func load(_ url: URL) async throws -> Double {
        guard let media = VLCMedia(url: url) else { throw PlaybackError.unsupportedFormat }
        let status = await VLCParseRequest.parse(media, timeout: parseTimeout)

        let playable = media.tracksInformation.contains { $0.type == .video || $0.type == .audio }
        switch status {
        case .done where playable:
            break
        case .timeout:
            // A file libVLC cannot read in time (very large, or on slow
            // storage) may still play. Let playback decide: stopping without
            // ever finding a track is a failure.
            break
        default:
            throw PlaybackError.unsupportedFormat
        }

        hasMediaTracks = playable
        self.url = url
        self.media = media
        player.media = media
        let milliseconds = media.length.value?.doubleValue ?? 0
        duration = milliseconds > 0 ? milliseconds / 1000 : 0
        startTimer()
        return duration
    }

    func play() {
        hasStarted = true
        player.play()
        if let seconds = pendingSeek {
            // Setting the time straight after `play()` starts there, with the
            // media's own timeline. (The `:start-time` media option also
            // starts there, but libVLC 4 then counts time from that point, so
            // a 10 s clip started at 6 s reports 0 s of 4 s.)
            pendingSeek = nil
            player.time = VLCTime(int: Int32(seconds * 1000))
        }
    }

    func pause() {
        player.pause()
    }

    func seek(to seconds: Double, precise: Bool) {
        // VLC can only seek media that is running; remember the target until
        // the next `play()`.
        guard hasStarted, !isStopped else {
            pendingSeek = seconds
            return
        }
        player.time = VLCTime(int: Int32(seconds * 1000))
        videoView?.playbackStateChanged()
        if player.state == .paused {
            // libVLC moves the clock but keeps showing the old picture while
            // paused; stepping one frame makes it draw the new position.
            player.gotoNextFrame()
        }
    }

    func seekPrecisely(to seconds: Double) async {
        seek(to: seconds, precise: true)
    }

    func setRate(_ rate: Float, applyNow: Bool) {
        // VLC keeps the rate across play and pause, so it is applied either way.
        player.rate = rate
    }

    func stop() {
        videoView?.setPictureInPicture(false)
        timer?.invalidate()
        timer = nil
        player.stop()
        player.drawable = nil
        media = nil
    }

    func makeVideoView() -> UIView {
        let view = VLCVideoView(player: player)
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false   // the player's tap layer handles touches
        view.onPictureInPictureChange = { [weak self] possible, active in
            self?.onEvent?(.pictureInPicture(possible: possible, active: active))
        }
        player.drawable = view
        videoView = view
        return view
    }

    func setPictureInPicture(_ active: Bool) {
        videoView?.setPictureInPicture(active)
    }

    /// libVLC's thumbnailer opens the file a second time, so making a
    /// preview does not disturb playback. It is told the height, from the
    /// shape of the video playing, as it does not keep the shape itself.
    func previewImage(at seconds: Double, width: CGFloat) async -> CGImage? {
        guard let url, let media = VLCMedia(url: url) else { return nil }
        let size = player.videoSize
        let height = size.width > 0 && size.height > 0 ? (width * size.height / size.width).rounded() : 0
        return await VLCThumbnailRequest.thumbnail(of: media, at: seconds, width: width, height: height,
                                                   timeout: .seconds(3))
    }

    /// libVLC has no stretch mode. Telling it the picture has the view's
    /// shape, and fitting that, fills the view exactly. The size comes from
    /// the player's layout rather than the view's bounds: SwiftUI updates the
    /// view before resizing it, and setting the old shape first made libVLC
    /// draw that one while paused and drop the new one.
    func updateVideoView(_ view: UIView, gravity: VideoGravity, size: CGSize) {
        let aspect: String? = switch gravity {
        case .stretch where size.width >= 1 && size.height >= 1:
            "\(Int(size.width.rounded())):\(Int(size.height.rounded()))"
        default:
            nil
        }
        let fit: VLCMediaPlayer.VideoFitMode = gravity == .fill ? .larger : .smaller
        if player.videoFitMode != fit { player.videoFitMode = fit }
        if player.videoAspectRatio != aspect {
            player.videoAspectRatio = aspect
            // A new aspect ratio applies from the next decoded frame, so while
            // paused step one frame to show it (as `seek` does).
            if player.state == .paused { player.gotoNextFrame() }
        }
    }

    /// The aspect ratio libVLC is told to draw at, or nil for the video's own.
    var videoAspectRatio: String? { player.videoAspectRatio }

    // MARK: Polling

    private var isStopped: Bool {
        lastState == .stopped || lastState == .stopping
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func readChapters() {
        chapterPollsLeft -= 1
        // VLCKit 4.0.0-a27 lists no chapters for title -1, which its header
        // says means the current title, so the index is passed explicitly.
        let descriptions = player.chapterDescriptions(ofTitle: max(player.currentTitleIndex, 0))
        guard !descriptions.isEmpty else { return }
        chapterPollsLeft = 0
        let raw = descriptions.map { description -> (title: String?, start: Double) in
            let ms = description.timeOffset.value?.doubleValue ?? -1
            return (title: description.name, start: ms >= 0 ? ms / 1000 : -1)
        }
        onEvent?(.chaptersChanged(Chapter.normalized(raw, duration: duration)))
    }

    private func poll() {
        let state = player.state
        defer { lastState = state }
        if state != lastState { videoView?.playbackStateChanged() }
        if !hasMediaTracks, !player.videoTracks.isEmpty || !player.audioTracks.isEmpty {
            hasMediaTracks = true
        }

        switch state {
        case .playing, .paused:
            if duration <= 0, let ms = media?.length.value?.doubleValue, ms > 0 {
                duration = ms / 1000
                onEvent?(.durationChanged(duration))
            }
            if chapterPollsLeft > 0 { readChapters() }
            if let ms = player.time.value?.doubleValue {
                onEvent?(.tick(time: ms / 1000, isPlaying: state == .playing))
            }
        case .stopped where hasStarted && lastState != .stopped && !hasMediaTracks:
            // Opened and stopped without finding anything to play.
            onEvent?(.failed(message: PlayerController.unsupportedFormatMessage))
        case .stopped where hasStarted && lastState != .stopped:
            // libVLC stops at the end of the media.
            onEvent?(.tick(time: duration, isPlaying: false))
            onEvent?(.reachedEnd)
        case .error where lastState != .error:
            onEvent?(.failed(message: PlayerController.unsupportedFormatMessage))
        default:
            break
        }
    }
}
