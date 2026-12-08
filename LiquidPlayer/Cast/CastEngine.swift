import GoogleCast
import UIKit

/// Plays the video on a Google Cast receiver (Chromecast, Google TV) with
/// Google's Default Media Receiver, through the session's remote media
/// client. The player drives it like the other engines; its video view only
/// says where the video is playing.
@MainActor
final class CastEngine: NSObject, PlaybackEngine, GCKRemoteMediaClientListener, GCKRequestDelegate {
    var onEvent: ((PlaybackEvent) -> Void)?
    let deviceName: String

    /// Subtitles sent with the video as a WebVTT text track, shown by the
    /// receiver.
    struct Subtitles {
        var webVTT: String
        var language: String?
        var name: String
    }
    /// Set before `load`.
    var subtitles: Subtitles?

    enum CastError: LocalizedError {
        case notPlayed(String)
        var errorDescription: String? {
            switch self {
            case let .notPlayed(device): "\(device) couldn’t play this video. It may use a codec the Chromecast doesn’t support."
            }
        }
    }

    private let client: GCKRemoteMediaClient
    private let title: String
    /// Serves a file on the iPad (and subtitles) to the receiver.
    private(set) var server: CastMediaServer?
    private var timer: Timer?
    private var rate: Float = 1
    private var isLoaded = false
    private var sentEnd = false
    private var lastDuration = 0.0
    /// The media as loaded, to load again after it has finished: a
    /// receiver's media session ends with the video and ignores Play.
    private var loadedMedia: GCKMediaInformation?
    private var activeTracks: [NSNumber]?
    /// Where to start when the finished media is loaded again.
    private var restartAt = 0.0
    /// Requests sent, waiting for the receiver's answer.
    private var waiting: [ObjectIdentifier: CheckedContinuation<Bool, Never>] = [:]

    init(client: GCKRemoteMediaClient, deviceName: String, title: String) {
        self.client = client
        self.deviceName = deviceName
        self.title = title
    }

    func load(_ url: URL) async throws -> Double {
        guard let contentType = CastMedia.contentType(for: url) else { throw PlaybackError.unsupportedFormat }
        var contentURL = url
        var tracks: [GCKMediaTrack] = []
        if url.isFileURL {
            let server = try await CastMediaServer.start()
            self.server = server
            contentURL = server.publish(file: url, contentType: contentType)
        }
        if let subtitles {
            if server == nil { server = try? await CastMediaServer.start() }
            if let server {
                let address = server.publish(Data(subtitles.webVTT.utf8), name: "subtitles.vtt", contentType: "text/vtt")
                if let track = GCKMediaTrack(identifier: 1, contentIdentifier: address.absoluteString,
                                             contentType: "text/vtt", type: .text, textSubtype: .subtitles,
                                             name: subtitles.name, languageCode: subtitles.language, customData: nil) {
                    tracks.append(track)
                }
            }
        }

        let metadata = GCKMediaMetadata(metadataType: .movie)
        metadata.setString(title, forKey: kGCKMetadataKeyTitle)
        let media = GCKMediaInformationBuilder(contentURL: contentURL)
        media.contentType = contentType
        media.streamType = .buffered
        media.metadata = metadata
        if !tracks.isEmpty { media.mediaTracks = tracks }
        loadedMedia = media.build()
        activeTracks = tracks.isEmpty ? nil : [1]

        client.add(self)
        guard await perform(client.loadMedia(with: loadRequest(autoplay: false, at: 0)), timeout: 30) else {
            client.remove(self)
            server?.stop()
            throw CastError.notPlayed(deviceName)
        }
        isLoaded = true
        startTicking()
        let duration = client.mediaStatus?.mediaInformation?.streamDuration ?? 0
        lastDuration = duration.isFinite ? duration : 0
        return lastDuration
    }

    private func loadRequest(autoplay: Bool, at start: Double) -> GCKMediaLoadRequestData {
        let request = GCKMediaLoadRequestDataBuilder()
        request.mediaInformation = loadedMedia
        request.autoplay = NSNumber(value: autoplay)
        request.startTime = start
        request.playbackRate = rate
        request.activeTrackIDs = activeTracks
        return request.build()
    }

    /// Whether the receiver's media session has ended (played out, stopped).
    private var isIdle: Bool { client.mediaStatus.map { $0.playerState == .idle } ?? true }

    func play() {
        guard isLoaded else { return }
        sentEnd = false
        if isIdle {
            client.loadMedia(with: loadRequest(autoplay: true, at: restartAt))
            restartAt = 0
        } else {
            client.play()
        }
    }

    func pause() {
        guard isLoaded else { return }
        client.pause()
    }

    func seek(to seconds: Double, precise: Bool) {
        guard isLoaded else { return }
        if isIdle { restartAt = seconds } else { client.seek(with: seekOptions(seconds)) }
    }

    func seekPrecisely(to seconds: Double) async {
        guard isLoaded else { return }
        if isIdle { restartAt = seconds; return }
        _ = await perform(client.seek(with: seekOptions(seconds)), timeout: 15)
    }

    private func seekOptions(_ seconds: Double) -> GCKMediaSeekOptions {
        let options = GCKMediaSeekOptions()
        options.interval = max(seconds, 0)
        return options
    }

    func setRate(_ rate: Float, applyNow: Bool) {
        // The Default Media Receiver plays from 0.5× to 2×.
        self.rate = min(max(rate, 0.5), 2)
        if isLoaded { client.setPlaybackRate(self.rate) }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        client.remove(self)
        if isLoaded { client.stop() }
        isLoaded = false
        server?.stop()
        server = nil
        for continuation in waiting.values { continuation.resume(returning: false) }
        waiting = [:]
    }

    func makeVideoView() -> UIView {
        CastPlaceholderView(deviceName: deviceName)
    }

    func updateVideoView(_ view: UIView, gravity: VideoGravity, size: CGSize) {}

    // MARK: Progress

    private func startTicking() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard let status = client.mediaStatus else { return }
        switch status.playerState {
        case .playing, .buffering:
            onEvent?(.tick(time: client.approximateStreamPosition(), isPlaying: true))
        case .paused:
            onEvent?(.tick(time: client.approximateStreamPosition(), isPlaying: false))
        default:
            break
        }
    }

    nonisolated func remoteMediaClient(_ client: GCKRemoteMediaClient, didUpdate mediaStatus: GCKMediaStatus?) {
        MainActor.assumeIsolated { statusChanged(mediaStatus) }
    }

    private func statusChanged(_ status: GCKMediaStatus?) {
        guard isLoaded, let status else { return }
        if let duration = status.mediaInformation?.streamDuration, duration.isFinite, duration > 0,
           abs(duration - lastDuration) > 0.5 {
            lastDuration = duration
            onEvent?(.durationChanged(duration))
        }
        guard status.playerState == .idle else { return }
        switch status.idleReason {
        case .finished:
            if !sentEnd {
                sentEnd = true
                onEvent?(.reachedEnd)
            }
        case .error:
            onEvent?(.failed(message: CastError.notPlayed(deviceName).errorDescription ?? ""))
        default:
            break
        }
    }

    // MARK: Requests

    /// Sends `request` and waits for the receiver to finish it (true) or
    /// fail, or for `timeout` seconds to pass (false).
    private func perform(_ request: GCKRequest, timeout: Double) async -> Bool {
        let key = ObjectIdentifier(request)
        request.delegate = self
        let timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            self?.finish(key, success: false)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { continuation in
            waiting[key] = continuation
        }
    }

    private func finish(_ key: ObjectIdentifier, success: Bool) {
        waiting.removeValue(forKey: key)?.resume(returning: success)
    }

    nonisolated func requestDidComplete(_ request: GCKRequest) {
        let key = ObjectIdentifier(request)
        MainActor.assumeIsolated { finish(key, success: true) }
    }

    nonisolated func request(_ request: GCKRequest, didFailWithError error: GCKError) {
        let key = ObjectIdentifier(request)
        MainActor.assumeIsolated { finish(key, success: false) }
    }

    nonisolated func request(_ request: GCKRequest, didAbortWith abortReason: GCKRequestAbortReason) {
        let key = ObjectIdentifier(request)
        MainActor.assumeIsolated { finish(key, success: false) }
    }
}

/// What the player shows in place of the picture while casting.
final class CastPlaceholderView: UIView {
    init(deviceName: String) {
        super.init(frame: .zero)
        backgroundColor = .black
        let icon = UIImageView(image: UIImage(systemName: "tv.badge.wifi",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 56, weight: .medium)))
        icon.tintColor = UIColor.white.withAlphaComponent(0.85)
        let label = UILabel()
        label.text = "Playing on \(deviceName)"
        label.font = .preferredFont(forTextStyle: .title3).withTraits(.traitBold)
        label.textColor = UIColor.white.withAlphaComponent(0.85)
        label.textAlignment = .center
        label.numberOfLines = 2
        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "Playing on \(deviceName)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private extension UIFont {
    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: 0) } ?? self
    }
}
