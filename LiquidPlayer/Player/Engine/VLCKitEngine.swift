import AVFoundation
import ImageIO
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

    /// libVLC with VLCKit's own options, and second subtitles at the top,
    /// as the player draws them (libVLC otherwise puts both tracks at the
    /// bottom, over each other). It is an option of the libVLC instance; one
    /// given with the media does nothing.
    private static let library = VLCLibrary(options: ["--secondary-sub-alignment=4"])
    private let player = VLCMediaPlayer(library: VLCKitEngine.library)
    private var media: VLCMedia?
    private var url: URL?
    private weak var videoView: VLCVideoView?
    private var timer: Timer?
    private var duration: Double = 0

    /// True once `play()` has started the media at least once.
    private var hasStarted = false
    /// When playback was last started from a stop.
    private var startedAt: ContinuousClock.Instant?
    /// The first `play()` waits for the video view to be laid out (see
    /// `play()`); set while it waits.
    private var startWhenLaidOut: Task<Void, Never>?
    /// A seek asked for while nothing is playing; applied when playback runs.
    private var pendingSeek: Double?
    private var lastState: VLCMediaPlayerState = .nothingSpecial
    /// True once libVLC has found an audio or video track, so a stop means
    /// the end of the media rather than a file it could not decode.
    private var hasMediaTracks = false
    /// libVLC lists chapters only once the media is open; it is asked on
    /// each poll until it has, for the first few seconds.
    private var chapterPollsLeft = 20
    /// The tracks last reported; libVLC adds them as it finds them.
    private var reportedTrackIDs: [String] = []
    /// The subtitle tracks the player wants libVLC to draw.
    private var shownSubtitleIDs: [String] = []
    /// The subtitle size asked for (1 is libVLC's own), and the size of the
    /// view libVLC draws in, which together give the scale libVLC is told.
    private var subtitleScale: Double = 1
    /// The delay the player asked for, in seconds.
    private var subtitleDelay: Double = 0
    /// While Picture in Picture shows, what libVLC draws in place of the
    /// player, and its delay. libVLC blends the subtitles it draws into the
    /// frames of the Picture in Picture window, and the player's own are not
    /// in it.
    private var pictureInPictureSubtitles: (sources: [SubtitleTrack.Source], delay: Double)?
    /// Text subtitle files given to libVLC for Picture in Picture, with the
    /// track it made of each once it lists it (the tracks before tell which
    /// is new). The player lists the files itself, so these tracks are not
    /// reported.
    private var addedSubtitleFiles: [(url: URL, trackID: String?, before: Set<String>)] = []
    private var viewSize: CGSize = .zero

    /// How long to wait for VLC to read the file's tracks and length before
    /// letting playback decide.
    private let parseTimeout: Duration

    init(parseTimeout: Duration = .seconds(2)) {
        self.parseTimeout = parseTimeout
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            MainActor.assumeIsolated { self?.audioInterrupted(began: type == .began) }
        }
    }

    // MARK: Audio interruptions

    private var interruptionObserver: NSObjectProtocol?
    private var playingWhenInterrupted = false
    private var restoreSound: Task<Void, Never>?
    /// How many times the sound was brought back after an interruption.
    private(set) var soundRestarts = 0

    /// When another app takes the sound (a call, a song) during Picture in
    /// Picture, the video stops, and when the interruption ends it plays on
    /// without sound until the next pause and play. libVLC's audio output
    /// (avsamplebuffer.m) brings its renderer's rate back only when it is
    /// told to unpause; around an interruption it reactivates the audio
    /// session and lets the player go on, but leaves the rate at 0. So once
    /// libVLC plays again after an interruption (by itself, or because it
    /// never paused), the engine pauses and plays once, as that pause and
    /// play does by hand.
    private func audioInterrupted(began: Bool) {
        if began {
            restoreSound?.cancel()
            restoreSound = nil
            // libVLC may have paused already; the last poll still knows.
            playingWhenInterrupted = playingWhenInterrupted || lastState == .playing || player.isPlaying
            return
        }
        guard playingWhenInterrupted else { return }
        playingWhenInterrupted = false
        restoreSound = Task { [weak self] in
            // libVLC resumes a moment after the interruption ends, if the
            // system says it should; if it does not, the next play() starts
            // the renderer as usual.
            let deadline = ContinuousClock.now + .seconds(3)
            while ContinuousClock.now < deadline, !Task.isCancelled, self?.player.state != .playing {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard let self, !Task.isCancelled, player.state == .playing else { return }
            player.pause()
            let paused = ContinuousClock.now + .seconds(1)
            while ContinuousClock.now < paused, !Task.isCancelled, player.state == .playing {
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !Task.isCancelled else { return }
            player.play()
            soundRestarts += 1
            restoreSound = nil
        }
    }

    func load(_ url: URL) async throws -> Double {
        guard let media = VLCMedia(url: url) else { throw PlaybackError.unsupportedFormat }
        // The player lists subtitle files beside the video itself and draws
        // the text ones; libVLC would otherwise load and draw them too.
        media.addOption(":no-sub-autodetect-file")
        // A network stream is not read ahead (the parser reads local files
        // only); playback finds its tracks, and stopping without any is a
        // failure, as for a time-out below.
        let status = url.isFileURL ? await VLCParseRequest.parse(media, timeout: parseTimeout) : .timeout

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

    /// libVLC opens its video output in the view's size when playback starts.
    /// If the view is given its size a few milliseconds after that, libVLC
    /// misses it for good and draws the video small in the top-left corner
    /// (seen when it took over an MP4 from AVFoundation, whose view swap lays
    /// the new view out just then). So the first start waits until the view
    /// is in a window with a size that has held for a moment, or half a
    /// second at most (with no view on screen, as in tests).
    func play() {
        guard startWhenLaidOut == nil else { return }   // starting already
        guard !hasStarted, let view = videoView else { return start() }
        startWhenLaidOut = Task { [weak self] in
            let deadline = ContinuousClock.now + .milliseconds(500)
            var settled: (size: CGSize, since: ContinuousClock.Instant)?
            while ContinuousClock.now < deadline, !Task.isCancelled {
                let size = view.window == nil ? .zero : view.bounds.size
                if size.width < 1 || size.height < 1 || settled?.size != size {
                    settled = size.width < 1 || size.height < 1 ? nil : (size, .now)
                } else if let settled, ContinuousClock.now - settled.since >= .milliseconds(50) {
                    break
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            guard let self, !Task.isCancelled else { return }
            startWhenLaidOut = nil
            start()
        }
    }

    private func start() {
        hasStarted = true
        // libVLC is stopped once it has the media. A stop seen after this
        // ends this start (the end of the media, or a file it could not
        // play), even if libVLC passes through opening between two polls.
        if lastState == .stopped || lastState == .nothingSpecial {
            lastState = .opening
            startedAt = .now
        }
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
        startWhenLaidOut?.cancel()
        startWhenLaidOut = nil
        restoreSound?.cancel()
        restoreSound = nil
        playingWhenInterrupted = false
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
        startWhenLaidOut?.cancel()
        startWhenLaidOut = nil
        restoreSound?.cancel()
        restoreSound = nil
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        interruptionObserver = nil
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
        if viewSize != size {
            viewSize = size
            applySubtitleScale()
        }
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
        let hidden = Set(addedSubtitleFiles.compactMap(\.trackID))
        let audio = player.audioTracks, video = player.videoTracks
        let text = player.textTracks.filter { !hidden.contains($0.trackId) }
        let ids = (audio + video + text).map(\.trackId)
        guard ids != reportedTrackIDs else { return }
        reportedTrackIDs = ids
        onEvent?(.tracksChanged(audio.map { Self.track($0, kind: .audio) } + video.map { Self.track($0, kind: .video) }
            + text.map { Self.track($0, kind: .subtitle) }))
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
        case "subt": return "Text"
        case "ssa ": return "ASS"
        case "tx3g": return "Timed Text"
        case "wvtt", "webv": return "WebVTT"
        case "ttml": return "TTML"
        case "bdpg", "pgs ": return "PGS"
        case "spu ", "spub": return "VobSub"
        case "dvbs": return "DVB"
        case "xsub": return "XSUB"
        case "cc1 ", "c608", "c708": return "Closed Captions"
        default: return nil
        }
    }

    /// The tracks libVLC is playing.
    var selectedTrackIDs: [String] {
        (player.audioTracks + player.videoTracks).filter(\.isSelected).map(\.trackId)
    }

    func selectTrack(_ track: MediaTrack) {
        guard track.kind != .subtitle else { return }
        let tracks = track.kind == .audio ? player.audioTracks : player.videoTracks
        tracks.first { $0.trackId == track.id }?.isSelectedExclusively = true
    }

    // MARK: Subtitles

    /// The text tracks of MKV and WebM files are read by the player, which
    /// draws them itself with its own styles; libVLC draws the rest
    /// (picture-based tracks, and text in other containers).
    func subtitleCues(for track: MediaTrack) async -> [SubtitleCue]? {
        guard let url, let index = player.textTracks.firstIndex(where: { $0.trackId == track.id }) else { return nil }
        let language = track.language
        return await Task.detached(priority: .userInitiated) {
            Self.matroskaCues(in: url, subtitleIndex: index, language: language)
        }.value
    }

    /// libVLC lists a Matroska file's subtitle tracks in the file's order
    /// (tracks it is given later come after them), so the track at `index`
    /// is the file's subtitle track at `index`, if their languages agree.
    nonisolated static func matroskaCues(in url: URL, subtitleIndex index: Int, language: String?) -> [SubtitleCue]? {
        guard url.isFileURL, MatroskaSubtitleReader.isMatroska(url),
              let tracks = try? MatroskaSubtitleReader.tracks(in: url), index < tracks.count else { return nil }
        let track = tracks[index]
        if let language, let other = track.language,
           TrackLanguage.normalized(language) != TrackLanguage.normalized(other) {
            return nil
        }
        return (try? MatroskaSubtitleReader.cues(in: url, track: track.number)) ?? nil
    }

    func showSubtitles(_ tracks: [MediaTrack]) {
        shownSubtitleIDs = tracks.map(\.id)
        applySubtitleSelection()
    }

    func drawSubtitlesInPictureInPicture(_ sources: [SubtitleTrack.Source]?, delay: Double) {
        pictureInPictureSubtitles = sources.map { ($0, delay) }
        for case let .file(url) in sources ?? [] where !addedSubtitleFiles.contains(where: { $0.url == url }) {
            let before = Set(player.textTracks.map(\.trackId))
            if player.addPlaybackSlave(url, type: .subtitle, enforce: false) == 0 {
                addedSubtitleFiles.append((url, nil, before))
            }
        }
        findAddedSubtitleTracks()
        applySubtitleSelection()
        applySubtitleDelay()
    }

    /// libVLC lists a file's track a moment after it is added.
    private func findAddedSubtitleTracks() {
        guard addedSubtitleFiles.contains(where: { $0.trackID == nil }) else { return }
        var claimed = Set(addedSubtitleFiles.compactMap(\.trackID)).union(reportedTrackIDs)
        for index in addedSubtitleFiles.indices where addedSubtitleFiles[index].trackID == nil {
            let file = addedSubtitleFiles[index]
            guard let track = player.textTracks.first(where: {
                !file.before.contains($0.trackId) && !claimed.contains($0.trackId)
            }) else { break }
            addedSubtitleFiles[index].trackID = track.trackId
            claimed.insert(track.trackId)
        }
    }

    /// The libVLC tracks to draw now.
    private var wantedSubtitleIDs: [String] {
        guard let sources = pictureInPictureSubtitles?.sources else { return shownSubtitleIDs }
        return sources.compactMap { source in
            switch source {
            case let .embedded(id): id
            case let .file(url): addedSubtitleFiles.first { $0.url == url }?.trackID
            }
        }
    }

    /// libVLC 4 shows a second selected track as secondary subtitles.
    private func applySubtitleSelection() {
        let available = player.textTracks
        let wanted = wantedSubtitleIDs.compactMap { id in available.first { $0.trackId == id } }
        let selected = available.filter(\.isSelected).map(\.trackId)
        // libVLC lists them in its own order, whatever the order chosen.
        guard Set(selected) != Set(wanted.map(\.trackId)) else { return }
        if wanted.isEmpty {
            player.deselectAllTextTracks()
        } else {
            // libVLC makes the first of them in its own list the primary (at
            // the bottom), whatever the order or timing of the choice.
            player.selectTextTracks(wanted)
        }
    }

    /// The text size libVLC is told (1 is its own).
    var subtitleFontScale: Float { player.currentSubTitleFontScale }

    /// The text tracks libVLC is drawing.
    var selectedSubtitleIDs: [String] {
        player.textTracks.filter(\.isSelected).map(\.trackId)
    }

    func setSubtitleDelay(_ seconds: Double) {
        subtitleDelay = seconds
        applySubtitleDelay()
    }

    private func applySubtitleDelay() {
        let seconds = pictureInPictureSubtitles?.delay ?? subtitleDelay
        let microseconds = Int((seconds * 1_000_000).rounded())
        if player.currentVideoSubTitleDelay != microseconds { player.currentVideoSubTitleDelay = microseconds }
    }

    /// The delay libVLC draws its subtitles with, in seconds.
    var appliedSubtitleDelay: Double { Double(player.currentVideoSubTitleDelay) / 1_000_000 }

    func setSubtitleScale(_ scale: Double) {
        subtitleScale = scale
        applySubtitleScale()
    }

    /// libVLC sizes its text from the height of the view, so in portrait it
    /// would be larger than in landscape (and than the subtitles the player
    /// draws, sized from the shorter side); it is scaled down to match.
    private func applySubtitleScale() {
        let portrait = viewSize.height > viewSize.width && viewSize.width > 0
        let value = Float(subtitleScale * (portrait ? viewSize.width / viewSize.height : 1))
        if player.currentSubTitleFontScale != value { player.currentSubTitleFontScale = value }
    }

    func addSubtitleFile(_ url: URL) -> Bool {
        player.addPlaybackSlave(url, type: .subtitle, enforce: false) == 0
    }

    /// libVLC's snapshot of the picture it shows, which includes the
    /// subtitles it draws. Without them, while it is drawing some, the frame
    /// comes from its thumbnailer instead, which decodes the file separately.
    func currentFrame(withSubtitles: Bool) async -> CGImage? {
        if !withSubtitles, !selectedSubtitleIDs.isEmpty, let url, let media = VLCMedia(url: url) {
            let size = player.videoSize
            let time = (player.time.value?.doubleValue ?? 0) / 1000
            return await VLCThumbnailRequest.thumbnail(of: media, at: time, width: size.width, height: size.height,
                                                       timeout: .seconds(5))
        }
        let file = URL.temporaryDirectory.appending(path: "snapshot-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        player.saveVideoSnapshot(at: file.path(percentEncoded: false), withWidth: 0, andHeight: 0)
        // libVLC writes the file from its own thread when the next picture
        // is shown; while paused, stepping a frame would move the video, so
        // the wait is long enough for the picture it already has.
        for _ in 0..<60 {
            if let data = try? Data(contentsOf: file), let source = CGImageSourceCreateWithData(data as CFData, nil),
               CGImageSourceGetStatus(source) == .statusComplete,
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                return image
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    private func poll() {
        let state = player.state
        // libVLC may still say stopped for a moment after being started.
        if state == .stopped, let startedAt, ContinuousClock.now - startedAt < .milliseconds(300) { return }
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
            findAddedSubtitleTracks()
            reportTracksIfChanged()
            // libVLC turns on a file's default subtitles by itself, each time
            // it opens the file (again after playing to the end); the
            // player's choice stands until it says otherwise.
            applySubtitleSelection()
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
