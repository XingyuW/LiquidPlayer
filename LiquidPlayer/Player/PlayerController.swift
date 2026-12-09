import Foundation
import Observation

/// Publishes the state the controls need and applies the player's rules
/// (resume position, restart at the end, skip limits, scrubbing). The media
/// work is done by a `PlaybackEngine`, chosen by `PlaybackRouting`; if that
/// engine cannot open the file, the fallback engine (if any) gets a turn.
/// The initializer is deliberately cheap; call `start()` when the view appears.
@MainActor
@Observable
final class PlayerController {
    /// Replaced once, by the fallback, if the first engine cannot open the
    /// file, and by a Cast receiver's engine while casting.
    private(set) var engine: any PlaybackEngine
    /// The engine playing on this iPad, kept loaded and paused while the
    /// video plays on a Cast receiver.
    @ObservationIgnored private var localEngine: (any PlaybackEngine)?
    /// The Cast receiver's name while the video plays on it.
    private(set) var castDeviceName: String?
    var isCasting: Bool { castDeviceName != nil }
    /// Why the video could not be cast, until shown.
    var castError: String?

    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var rate: Float = 1
    private(set) var isScrubbing = false
    private(set) var errorMessage: String?
    private(set) var canPictureInPicture = false
    /// Goes up by one each time the video plays to its end.
    private(set) var endCount = 0
    private(set) var isPictureInPictureActive = false
    /// The file's chapters, empty until the engine has read them.
    private(set) var chapters: [Chapter] = []
    /// Intros and end credits found from the chapter names.
    private(set) var skippableSegments: [SkippableSegment] = []
    /// The kinds of segment skipped as soon as they start playing.
    var autoSkip: Set<SkippableSegment.Kind> = []
    /// Segments already skipped automatically: going back into one plays it.
    @ObservationIgnored private var autoSkipped: [SkippableSegment] = []

    /// The media's audio and video tracks, empty until the engine has read them.
    private(set) var tracks: [MediaTrack] = []
    /// Subtitle tracks, the ones showing, and their timing.
    let subtitles = SubtitleController()
    /// The subtitles drawn into the picture while Picture in Picture shows.
    @ObservationIgnored private let pictureInPictureSubtitles = PictureInPictureSubtitles()

    /// The heights an adaptive (HLS) stream offers, highest first; empty for
    /// files, single-quality streams and engines that can't limit quality.
    private(set) var qualities: [StreamQuality] = []
    /// The highest quality allowed; nil for Auto.
    private(set) var quality: StreamQuality?
    /// Whether the video is showing on an AirPlay receiver or another display.
    private(set) var isPlayingExternally = false
    /// A network address rather than a file.
    var isStream: Bool { !url.isFileURL }
    /// The picture height being decoded (a stream's current variant).
    var playingHeight: Int? { engine.playingVideoSize.map { Int($0.height.rounded()) } }
    var audioTracks: [MediaTrack] { tracks.filter { $0.kind == .audio } }
    var videoTracks: [MediaTrack] { tracks.filter { $0.kind == .video } }
    /// Languages to choose the audio track by when the tracks arrive, best
    /// first. Empty keeps the track the file marks as its default.
    var preferredAudioLanguages: [String] = []
    @ObservationIgnored private var appliedAudioPreference = false

    /// Frames shown above the scrubber while seeking, made by the engine
    /// playing (the fallback engine's, after a fallback).
    @ObservationIgnored private(set) lazy var preview = SeekPreview { [weak self] time in
        // While casting, the engine on this iPad still has the file open.
        guard let self else { return nil }
        return await (self.localEngine ?? self.engine).previewImage(at: time, width: Self.previewWidth)
    }
    /// Pixel width of a preview frame: the bubble is 240 points wide.
    static let previewWidth: CGFloat = 480

    static let unsupportedFormatMessage = "Liquid Player can’t open this file. It may be damaged, or in a format that isn’t supported."

    private let url: URL
    private let startAt: Double
    @ObservationIgnored private var fallback: (() -> any PlaybackEngine)?
    @ObservationIgnored private var started = false

    /// With no `engine`, `PlaybackRouting` picks the engines for `url`.
    init(
        url: URL,
        startAt: Double,
        engine: (any PlaybackEngine)? = nil,
        fallback: (() -> any PlaybackEngine)? = nil
    ) {
        self.url = url
        self.startAt = startAt
        if let engine {
            self.engine = engine
            self.fallback = fallback
        } else {
            let route = PlaybackRouting.engines(for: url)
            self.engine = route.primary
            self.fallback = route.fallback
        }
    }

    /// Loads the media, seeks to the resume position and optionally starts
    /// playing. The returned task finishes when that is done (tests await it).
    @discardableResult
    func start(autoplay: Bool = true) -> Task<Void, Never>? {
        guard !started else { return nil }
        started = true

        engine.onEvent = { [weak self] event in self?.handle(event) }
        subtitles.engine = engine

        return Task {
            do {
                duration = try await load()
                subtitles.loadSidecars(for: url)
                if isStream, NetworkStream.isHLS(url), engine.canLimitQuality {
                    let found = StreamQuality.choices(from: await HLSPlaylist.load(url))
                    if engine.canLimitQuality { qualities = found }
                }
                if startAt > 5, startAt < duration - 5 {
                    currentTime = startAt
                    await engine.seekPrecisely(to: startAt)
                }
                if autoplay { play() }
            } catch PlaybackError.unsupportedFormat {
                errorMessage = Self.unsupportedFormatMessage
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Opens the file with the current engine, or with the fallback engine if
    /// the current one reports the format as unsupported.
    private func load() async throws -> Double {
        do {
            return try await engine.load(url)
        } catch PlaybackError.unsupportedFormat {
            guard let makeFallback = fallback else { throw PlaybackError.unsupportedFormat }
            fallback = nil
            engine.onEvent = nil
            engine.stop()
            engine = makeFallback()
            tracks = []
            canPictureInPicture = false
            isPictureInPictureActive = false
            engine.onEvent = { [weak self] event in self?.handle(event) }
            subtitles.engine = engine
            return try await engine.load(url)
        }
    }

    func stop() {
        pictureInPictureSubtitles.stop()
        engine.stop()
        localEngine?.stop()
        isPlaying = false
        subtitles.stop()
    }

    /// Tells the subtitles where playback is, after anything that moves it.
    private func playbackChanged() {
        subtitles.playbackChanged(time: currentTime, playing: isPlaying, rate: Double(rate))
    }

    // MARK: Casting

    /// Plays the video on `remote` (a Cast receiver) from where it is,
    /// playing or paused as it was. The engine on this iPad keeps the file
    /// open, paused, until `endRemotePlayback`. Called again while casting,
    /// it replaces the receiver's engine (to send other subtitles).
    func beginRemotePlayback(on remote: any PlaybackEngine, deviceName: String) async {
        guard errorMessage == nil, started else { return }
        let time = currentTime
        let wasPlaying = isPlaying
        engine.onEvent = nil
        if localEngine == nil {
            engine.pause()
            localEngine = engine
        } else {
            engine.stop()
        }
        engine = remote
        castDeviceName = deviceName
        isPlaying = false
        remote.onEvent = { [weak self] event in self?.handle(event) }
        remote.setRate(rate, applyNow: false)
        do {
            let length = try await remote.load(url)
            guard engine === remote else { return }   // ended, or replaced, meanwhile
            if length > 0 { duration = length }
            if time > 0.5 { await remote.seekPrecisely(to: time) }
            guard engine === remote else { return }
            currentTime = time
            if wasPlaying { play() } else { playbackChanged() }
        } catch {
            guard engine === remote else { return }
            endRemotePlayback()
            castError = if case PlaybackError.unsupportedFormat = error {
                CastMedia.unsupportedMessage(for: url)
            } else {
                (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    /// Brings the video back to this iPad, paused where the receiver was.
    func endRemotePlayback() {
        guard let local = localEngine else { return }
        engine.onEvent = nil
        engine.stop()
        engine = local
        localEngine = nil
        castDeviceName = nil
        isPlaying = false
        engine.onEvent = { [weak self] event in self?.handle(event) }
        engine.seek(to: currentTime, precise: true)
        playbackChanged()
    }

    // MARK: Transport

    func play() {
        if duration > 0, currentTime >= duration - 0.5 {
            currentTime = 0
            engine.seek(to: 0, precise: true)
        }
        engine.play()
        isPlaying = true
        playbackChanged()
    }

    func pause() {
        engine.pause()
        isPlaying = false
        playbackChanged()
    }

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    func skip(by delta: Double) {
        let target = min(max(currentTime + delta, 0), max(duration, 0))
        currentTime = target
        engine.seek(to: target, precise: true)
        playbackChanged()
    }

    /// Starts Picture in Picture, or stops it while it is showing.
    func togglePictureInPicture() {
        engine.setPictureInPicture(!isPictureInPictureActive)
    }

    /// Jumps to `time`, clamped to the video (for example from the Lock Screen).
    func seek(to time: Double) {
        skip(by: time - currentTime)
    }

    /// Limits a stream to `choice` and below (nil: Auto).
    func setQuality(_ choice: StreamQuality?) {
        quality = choice
        engine.limitQuality(choice)
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        engine.setRate(newRate, applyNow: isPlaying)
        playbackChanged()
    }

    // MARK: Chapters

    /// The chapter playing now, if the file has chapters.
    var currentChapterIndex: Int? { Chapter.index(at: currentTime, in: chapters) }

    /// The intro or credits playing now, offered for skipping.
    var activeSegment: SkippableSegment? {
        isScrubbing ? nil : SkippableSegment.active(at: currentTime, in: skippableSegments)
    }

    func goToChapter(_ index: Int) {
        guard chapters.indices.contains(index) else { return }
        seek(to: chapters[index].start)
    }

    /// Skips the intro or credits playing now.
    func skipActiveSegment() {
        if let segment = activeSegment { skip(past: segment) }
    }

    /// Credits that run to the end finish the video, so Repeat and Play Next
    /// carry on as if it had played out. The engine stops just short of the
    /// end, where both engines can pause and seek normally.
    private func skip(past segment: SkippableSegment) {
        guard duration > 0, segment.end >= duration - 0.5 else {
            seek(to: segment.end)
            return
        }
        engine.pause()
        let parked = max(duration - 0.25, 0)
        engine.seek(to: parked, precise: true)
        currentTime = parked
        isPlaying = false
        endCount += 1
    }

    // MARK: Scrubbing

    func beginScrubbing() {
        isScrubbing = true
        preview.request(currentTime)
    }

    func scrub(to time: Double) {
        currentTime = time
        engine.seek(to: time, precise: false)   // fast, approximate while dragging
        preview.request(time)
        playbackChanged()
    }

    func endScrubbing() {
        isScrubbing = false
        preview.clear()
        engine.seek(to: currentTime, precise: true)
    }

    // MARK: Engine events

    private func handle(_ event: PlaybackEvent) {
        switch event {
        case let .tick(time, playing):
            if !isScrubbing, time.isFinite {
                currentTime = time
            }
            isPlaying = playing
            playbackChanged()
            if playing, let segment = activeSegment, autoSkip.contains(segment.kind),
               !autoSkipped.contains(segment) {
                autoSkipped.append(segment)
                skip(past: segment)
            }
        case let .durationChanged(seconds):
            if seconds.isFinite, seconds > 0 { duration = seconds }
        case .reachedEnd:
            isPlaying = false
            endCount += 1
        case let .failed(message):
            errorMessage = message
        case let .pictureInPicture(possible, active):
            canPictureInPicture = possible
            if active != isPictureInPictureActive {
                isPictureInPictureActive = active
                burnSubtitles(active)
            }
        case let .chaptersChanged(list):
            chapters = list
            skippableSegments = SkippableSegment.find(in: list)
        case let .externalPlaybackChanged(active):
            isPlayingExternally = active
        case let .tracksChanged(list):
            tracks = list.filter { $0.kind != .subtitle }
            subtitles.engineTracksChanged(list.filter { $0.kind == .subtitle })
            applyAudioPreference()
        }
    }

    // MARK: Picture in Picture

    /// Picture in Picture shows the video alone, without the subtitles drawn
    /// over it, so while it shows (and subtitles are on) they are drawn into
    /// the video's frames, in the style chosen in Settings.
    private func burnSubtitles(_ active: Bool) {
        // VLCKit draws them itself, into the frames of its window.
        let showing = subtitles.showingSources
        engine.drawSubtitlesInPictureInPicture(active ? showing.sources : nil, delay: showing.delay)
        let subtitlesOn = !subtitles.allCues(for: .primary).isEmpty || !subtitles.allCues(for: .secondary).isEmpty
        guard active, subtitlesOn else {
            pictureInPictureSubtitles.stop()
            engine.burnSubtitles(nil) { _ in }
            return
        }
        let burnIn = pictureInPictureSubtitles.burnIn
        engine.burnSubtitles(burnIn) { [weak self] size in
            guard let self else { return }
            pictureInPictureSubtitles.start(time: { [weak self] in self?.currentTime ?? 0 }, subtitles: subtitles,
                                            style: { PlayerSettings.subtitleStyle(.standard) }, videoSize: { size })
        }
    }

    // MARK: Tracks

    /// Plays `track` instead of the other tracks of its kind.
    func selectTrack(_ track: MediaTrack) {
        engine.selectTrack(track)
        tracks = tracks.map { other in
            var other = other
            if other.kind == track.kind { other.isSelected = other.id == track.id }
            return other
        }
    }

    /// Once per video, when its audio tracks are first known.
    private func applyAudioPreference() {
        guard !appliedAudioPreference, !audioTracks.isEmpty else { return }
        appliedAudioPreference = true
        if let wanted = TrackLanguage.preferredTrack(audioTracks, preferred: preferredAudioLanguages),
           !wanted.isSelected {
            selectTrack(wanted)
        }
    }
}
