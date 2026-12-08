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
    /// How many tracks were last reported; libVLC adds them as it finds them.
    private var reportedTrackCount = 0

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

    // MARK: Tracks

    private func reportTracksIfChanged() {
        let audio = player.audioTracks, video = player.videoTracks
        guard audio.count + video.count != reportedTrackCount else { return }
        reportedTrackCount = audio.count + video.count
        onEvent?(.tracksChanged(audio.map { Self.track($0, kind: .audio) } + video.map { Self.track($0, kind: .video) }))
    }

    private static func track(_ track: VLCMediaPlayer.Track, kind: MediaTrack.Kind) -> MediaTrack {
        let description = track.codecName()
        let codec = codecName(vlcFourCC: track.codec) ?? (description.isEmpty ? nil : description)
        let channels = track.audio.map { Int($0.channelsNumber) }
        return MediaTrack(id: track.trackId, kind: kind, name: trackTitle(track.trackName), language: track.language,
                          channels: channels, codec: codec, isSelected: track.isSelected)
    }

    /// libVLC names a track "Track 1 - [English]", or "Commentary - [English]"
    /// when the file titles it. The menu shows the language itself, so only
    /// the title part is kept ("Track 1" is then left out as a generic name).
    static func trackTitle(_ name: String) -> String? {
        let title = name.replacingOccurrences(of: #" - \[[^\]]*\]$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }

    /// The same short names the AVFoundation engine gives, for libVLC's
    /// four-character codes (libVLC stores the first character in the
    /// lowest byte). Others keep libVLC's own description.
    static func codecName(vlcFourCC code: UInt32) -> String? {
        let bytes = withUnsafeBytes(of: code.littleEndian, Array.init)
        guard let text = String(bytes: bytes, encoding: .ascii) else { return nil }
        switch text {
        case "mp4a": return "AAC"
        case "alac": return "ALAC"
        case "flac": return "FLAC"
        case "a52 ": return "Dolby Digital"
        case "eac3": return "Dolby Digital Plus"
        case "mlp ", "trhd": return "Dolby TrueHD"
        case "dts ": return "DTS"
        case "Opus": return "Opus"
        case "vorb": return "Vorbis"
        case "mpga": return "MPEG Audio"   // layer 1, 2 or 3
        case "mp3 ": return "MP3"
        case "h264": return "H.264"
        case "hevc": return "HEVC"
        case "av01": return "AV1"
        case "VP90": return "VP9"
        case "VP80": return "VP8"
        case "mp4v": return "MPEG-4"
        default: return nil
        }
    }

    /// The tracks libVLC is playing.
    var selectedTrackIDs: [String] {
        (player.audioTracks + player.videoTracks).filter(\.isSelected).map(\.trackId)
    }

    func selectTrack(_ track: MediaTrack) {
        let tracks = track.kind == .audio ? player.audioTracks : player.videoTracks
        tracks.first { $0.trackId == track.id }?.isSelectedExclusively = true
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
            reportTracksIfChanged()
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
