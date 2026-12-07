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

    /// How long, in milliseconds, to wait for VLC to read the file's tracks
    /// and length before letting playback decide.
    private let parseTimeout: Int32

    init(parseTimeout: Int32 = 2_000) {
        self.parseTimeout = parseTimeout
    }

    func load(_ url: URL) async throws -> Double {
        guard let media = VLCMedia(url: url) else { throw PlaybackError.unsupportedFormat }
        let status = await ParseRequest.parse(media, timeout: parseTimeout)

        let playable = media.tracksInformation.contains { $0.type == .video || $0.type == .audio }
        switch status {
        case .done where playable:
            break
        case .timeout:
            // Some files never finish preparsing (for example AVIs whose
            // index libVLC wants to rebuild) yet play fine. Let playback
            // decide: stopping without ever finding a track is a failure.
            break
        default:
            throw PlaybackError.unsupportedFormat
        }

        hasMediaTracks = playable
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
        timer?.invalidate()
        timer = nil
        player.stop()
        player.drawable = nil
        media = nil
    }

    func makeVideoView() -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false   // the player's tap layer handles touches
        player.drawable = view
        return view
    }

    func updateVideoView(_ view: UIView, fill: Bool) {
        player.videoFitMode = fill ? .larger : .smaller
    }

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

    private func poll() {
        let state = player.state
        defer { lastState = state }
        if !hasMediaTracks, !player.videoTracks.isEmpty || !player.audioTracks.isEmpty {
            hasMediaTracks = true
        }

        switch state {
        case .playing, .paused:
            if duration <= 0, let ms = media?.length.value?.doubleValue, ms > 0 {
                duration = ms / 1000
                onEvent?(.durationChanged(duration))
            }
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

/// Bridges `VLCMediaParser`'s delegate callback to async/await. The callback
/// may arrive on any thread; the continuation is resumed exactly once.
private final class ParseRequest: NSObject, VLCMediaParserDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<VLCMediaParsedStatus, Never>?
    private let parser: VLCMediaParser

    private init(timeout: Int32) {
        parser = VLCMediaParser(library: VLCLibrary.shared(), timeout: timeout)
    }

    static func parse(_ media: VLCMedia, timeout: Int32) async -> VLCMediaParsedStatus {
        let request = ParseRequest(timeout: timeout)
        return await withCheckedContinuation { continuation in
            request.lock.withLock {
                request.continuation = continuation
                // The parser holds its delegate weakly, so the request keeps
                // itself alive until `finish` runs.
                request.retainUntilFinished = request
            }
            request.parser.delegate = request
            if request.parser.queue(media, options: [.parse]) != 0 {
                request.finish(.failed)
            }
        }
    }

    private var retainUntilFinished: ParseRequest?

    func mediaFinishedParsing(_ media: VLCMedia, with status: VLCMediaParsedStatus) {
        finish(status)
    }

    private func finish(_ status: VLCMediaParsedStatus) {
        let continuation = lock.withLock {
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.resume(returning: status)
        lock.withLock { retainUntilFinished = nil }
    }
}
