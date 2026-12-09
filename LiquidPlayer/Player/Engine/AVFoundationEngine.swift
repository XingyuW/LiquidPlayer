import AVFoundation
import CoreImage
import UIKit

/// Plays media with AVPlayer. This is the code that used to live directly
/// in `PlayerController`, moved here unchanged in behaviour.
@MainActor
final class AVFoundationEngine: PlaybackEngine {
    let player = AVPlayer()
    var onEvent: ((PlaybackEvent) -> Void)?

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private weak var videoView: PlayerLayerView?
    private(set) var pictureInPicture: LayerPictureInPicture?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var previewGenerator: AVAssetImageGenerator?
    /// The file's group of alternative audio tracks, if it has one.
    private var audioGroup: AVMediaSelectionGroup?
    /// The audio track to play when a file's audio tracks are not
    /// alternatives in a group. AVPlayer mixes every enabled track, and
    /// some tools mark all of them enabled, so the others are turned off.
    private var chosenAudioTrack: CMPersistentTrackID?
    private var burnInTask: Task<Void, Never>?
    /// Turns off the item's subtitle tracks once it lists them.
    private var subtitleTrackObservation: NSKeyValueObservation?
    /// A stream's subtitle choices (HLS renditions), which AVPlayer draws.
    private var legibleGroup: AVMediaSelectionGroup?
    /// Frames of a stream for screenshots: the image generator reads files only.
    private var videoOutput: AVPlayerItemVideoOutput?
    private var externalPlaybackObservation: NSKeyValueObservation?

    init() {
        // The file's default tracks play unless the player chooses others,
        // as with libVLC, rather than ones picked from the system language.
        player.appliesMediaSelectionCriteriaAutomatically = false
        // With an AirPlay receiver or a display connected by cable, the video
        // plays there full screen while the iPad keeps the controls.
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        externalPlaybackObservation = player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] player, _ in
            let active = player.isExternalPlaybackActive
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.onEvent?(.externalPlaybackChanged(active)) } }
        }
        // iOS pauses a player that is drawing into a layer when the app goes
        // to the background. Taking the player off the layer there lets the
        // sound carry on (with the audio background mode), and putting it
        // back on return shows the picture again.
        let center = NotificationCenter.default
        lifecycleObservers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setVideoAttached(false) }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setVideoAttached(true) }
            },
        ]
    }

    /// Whether the picture is drawn. False while the app is in the background.
    private(set) var isVideoAttached = true

    func setVideoAttached(_ attached: Bool) {
        // Picture in Picture draws from the layer, so it keeps the player.
        if !attached, pictureInPicture?.isActive == true { return }
        isVideoAttached = attached
        videoView?.playerLayer.player = attached ? player : nil
    }

    func load(_ url: URL) async throws -> Double {
        let item = AVPlayerItem(url: url)
        // Multichannel audio is spatialized on headphones that support it;
        // the setting decides whether mono and stereo are too.
        item.allowedAudioSpatializationFormats = PlayerSettings.spatializeStereo(.standard)
            ? .monoStereoAndMultichannel : .multichannel
        if !url.isFileURL {
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ])
            item.add(output)
            videoOutput = output
        }
        player.replaceCurrentItem(with: item)
        // The player draws subtitles itself. Subtitle tracks outside a media
        // selection group (as many tools write them) are drawn by AVPlayer
        // while they are enabled, so they are turned off as they appear.
        // The same goes for audio tracks outside a group: only the chosen
        // one stays on.
        chosenAudioTrack = nil
        subtitleTrackObservation = item.observe(\.tracks, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                for track in item.tracks where [.subtitle, .closedCaption].contains(track.assetTrack?.mediaType) {
                    track.isEnabled = false
                }
                MainActor.assumeIsolated { self?.playChosenAudio(of: item) }
            }
        }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 4),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEvent?(.reachedEnd) }
        }

        let length: CMTime, playable: Bool
        do {
            (length, playable) = try await item.asset.load(.duration, .isPlayable)
        } catch let error as NSError where error.domain == AVFoundationErrorDomain {
            // "Cannot Open" and the like: often a file of another kind with
            // an MP4 name (MKV, AVI), which VLCKit plays.
            throw PlaybackError.unsupportedFormat
        }
        guard playable else { throw PlaybackError.unsupportedFormat }
        if url.isFileURL, !(await NativeDecoding.plays(url)) { throw PlaybackError.unsupportedFormat }
        let seconds = length.seconds.isFinite ? length.seconds : 0
        Task { [weak self, asset = item.asset] in
            let chapters = await Self.chapters(of: asset, duration: seconds)
            if !chapters.isEmpty { self?.onEvent?(.chaptersChanged(chapters)) }
        }
        Task { [weak self] in
            guard let self else { return }
            let tracks = await readTracks(of: item)
            if !tracks.isEmpty { onEvent?(.tracksChanged(tracks)) }
        }
        return seconds
    }

    // MARK: Tracks

    /// The audio, video and text subtitle tracks of `item`. Alternative
    /// audio tracks (in one group, as multi-language files have them) are
    /// chosen through media selection; other tracks by turning them on and
    /// off. Subtitles are drawn by the player, so AVPlayer is told to show
    /// none.
    func readTracks(of item: AVPlayerItem) async -> [MediaTrack] {
        let asset = item.asset
        let audio = await Self.describe((try? await asset.loadTracks(withMediaType: .audio)) ?? [], kind: .audio)
        let video = await Self.describe((try? await asset.loadTracks(withMediaType: .video)) ?? [], kind: .video)

        var result: [MediaTrack] = []
        if let group = try? await asset.loadMediaSelectionGroup(for: .audible), group.options.count > 1 {
            audioGroup = group
            let selected = item.currentMediaSelection.selectedMediaOption(in: group)
            for (index, option) in group.options.enumerated() {
                // The options are made from the group's tracks, in order.
                let track = group.options.count == audio.count ? audio[index] : nil
                result.append(MediaTrack(
                    id: "option:\(index)", kind: .audio, name: nil,
                    language: option.extendedLanguageTag ?? option.locale?.identifier ?? track?.language,
                    channels: track?.channels, codec: track?.codec, isSelected: option == selected))
            }
        } else if audio.count > 1 {
            // Not alternatives: play the first the file enables (or the
            // first), not all of them together.
            let chosen = audio.first(where: \.isSelected) ?? audio[0]
            chosenAudioTrack = CMPersistentTrackID(chosen.id.dropFirst("track:".count))
            playChosenAudio(of: item)
            result += audio.map { track in
                var track = track
                track.isSelected = track.id == chosen.id
                return track
            }
        } else {
            result += audio
        }
        var streamSubtitles: [MediaTrack] = []
        if let legible = try? await asset.loadMediaSelectionGroup(for: .legible) {
            item.select(nil, in: legible)
            // A stream's subtitles can't be read ahead, so AVPlayer draws
            // the one chosen; a file's are read and drawn by the player.
            if !((asset as? AVURLAsset)?.url.isFileURL ?? true) {
                legibleGroup = legible
                streamSubtitles = legible.options.enumerated().compactMap { index, option in
                    guard !option.hasMediaCharacteristic(.containsOnlyForcedSubtitles) else { return nil }
                    return MediaTrack(id: "legible:\(index)", kind: .subtitle, name: option.displayName,
                                      language: option.extendedLanguageTag ?? option.locale?.identifier,
                                      channels: nil, codec: option.mediaType == .closedCaption ? "CEA-608" : "WebVTT",
                                      isSelected: false)
                }
            }
        }
        return result + video + (await Self.subtitleTracks(of: asset)) + streamSubtitles
    }

    /// The text subtitle tracks the player can read and draw.
    private static func subtitleTracks(of asset: AVAsset) async -> [MediaTrack] {
        var result: [MediaTrack] = []
        for type in [AVMediaType.text, .subtitle] {
            for track in (try? await asset.loadTracks(withMediaType: type)) ?? [] {
                let (language, code, formats) = (try? await track.load(.extendedLanguageTag, .languageCode,
                                                                       .formatDescriptions)) ?? (nil, nil, [])
                guard let format = formats.first,
                      let name = EmbeddedSubtitleReader.formatName(CMFormatDescriptionGetMediaSubType(format)) else { continue }
                result.append(MediaTrack(id: "subtitle:\(track.trackID)", kind: .subtitle, name: nil,
                                         language: language ?? code, codec: name, isSelected: false))
            }
        }
        return result
    }

    /// Draws the first of `tracks` that is a stream subtitle choice; AVPlayer
    /// shows one at a time.
    func showSubtitles(_ tracks: [MediaTrack]) {
        guard let item = player.currentItem, let group = legibleGroup else { return }
        let option = tracks.lazy.compactMap { track -> AVMediaSelectionOption? in
            guard track.id.hasPrefix("legible:"), let index = Int(track.id.dropFirst("legible:".count)),
                  group.options.indices.contains(index) else { return nil }
            return group.options[index]
        }.first
        item.select(option, in: group)
    }

    func subtitleCues(for track: MediaTrack) async -> [SubtitleCue]? {
        guard let asset = player.currentItem?.asset, track.id.hasPrefix("subtitle:"),
              let trackID = CMPersistentTrackID(track.id.dropFirst("subtitle:".count)) else { return nil }
        return (try? await EmbeddedSubtitleReader.cues(in: asset, trackID: trackID)) ?? []
    }

    /// Tracks as the menu lists them, each chosen by turning it on.
    private static func describe(_ tracks: [AVAssetTrack], kind: MediaTrack.Kind) async -> [MediaTrack] {
        var result: [MediaTrack] = []
        for track in tracks {
            let (language, code, enabled, formats) = (try? await track.load(
                .extendedLanguageTag, .languageCode, .isEnabled, .formatDescriptions)) ?? (nil, nil, true, [])
            let format = formats.first
            let channels = format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }
            result.append(MediaTrack(
                id: "track:\(track.trackID)", kind: kind, name: nil, language: language ?? code,
                channels: channels.map(Int.init), codec: format.flatMap { codecName(CMFormatDescriptionGetMediaSubType($0)) },
                isSelected: enabled))
        }
        return result
    }

    /// A short name for an audio or video codec's four-character code.
    static func codecName(_ code: FourCharCode) -> String? {
        switch code {
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: "AAC"
        case kAudioFormatAppleLossless: "ALAC"
        case kAudioFormatFLAC: "FLAC"
        case kAudioFormatAC3: "Dolby Digital"
        case kAudioFormatEnhancedAC3: "Dolby Digital Plus"
        case kAudioFormatOpus: "Opus"
        case kAudioFormatMPEGLayer3: "MP3"
        case kAudioFormatLinearPCM: "PCM"
        case kCMVideoCodecType_H264: "H.264"
        case kCMVideoCodecType_HEVC: "HEVC"
        case kCMVideoCodecType_DolbyVisionHEVC: "Dolby Vision"
        case kCMVideoCodecType_AV1: "AV1"
        case kCMVideoCodecType_VP9: "VP9"
        case kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes4444: "ProRes"
        default: nil
        }
    }

    func selectTrack(_ track: MediaTrack) {
        guard let item = player.currentItem else { return }
        if track.id.hasPrefix("option:"), let group = audioGroup,
           let index = Int(track.id.dropFirst("option:".count)), group.options.indices.contains(index) {
            item.select(group.options[index], in: group)
            return
        }
        guard track.kind != .subtitle else { return }
        if track.kind == .audio, chosenAudioTrack != nil {
            chosenAudioTrack = CMPersistentTrackID(track.id.dropFirst("track:".count))
        }
        let mediaType: AVMediaType = track.kind == .audio ? .audio : .video
        for playerTrack in item.tracks where playerTrack.assetTrack?.mediaType == mediaType {
            playerTrack.isEnabled = "track:\(playerTrack.assetTrack?.trackID ?? 0)" == track.id
        }
    }

    /// Turns on the chosen audio track of `item` and turns off the others,
    /// when its audio tracks are not a group of alternatives.
    private func playChosenAudio(of item: AVPlayerItem) {
        guard let chosen = chosenAudioTrack, item === player.currentItem else { return }
        for track in item.tracks where track.assetTrack?.mediaType == .audio {
            let wanted = track.assetTrack?.trackID == chosen
            if track.isEnabled != wanted { track.isEnabled = wanted }
        }
    }

    /// The chapters in an MP4 or QuickTime file, titled in the user's
    /// language when the file has more than one.
    static func chapters(of asset: AVAsset, duration: Double) async -> [Chapter] {
        let locales = (try? await asset.load(.availableChapterLocales)) ?? []
        let languages = Locale.preferredLanguages + locales.map(\.identifier)
        guard let groups = try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: languages) else {
            return []
        }
        var raw: [(title: String?, start: Double)] = []
        for group in groups {
            let item = AVMetadataItem.metadataItems(from: group.items, filteredByIdentifier: .commonIdentifierTitle).first
            let title = try? await item?.load(.stringValue)
            raw.append((title: title ?? nil, start: group.timeRange.start.seconds))
        }
        return Chapter.normalized(raw, duration: duration)
    }

    func play() {
        player.play()          // plays at `defaultRate`
    }

    func pause() {
        player.pause()
    }

    func seek(to seconds: Double, precise: Bool) {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        if precise {
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            player.seek(to: time)
        }
    }

    func seekPrecisely(to seconds: Double) async {
        _ = await player.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    func setRate(_ rate: Float, applyNow: Bool) {
        player.defaultRate = rate
        if applyNow { player.rate = rate }
    }

    // MARK: Streams

    var canLimitQuality: Bool { true }

    func limitQuality(_ quality: StreamQuality?) {
        guard let item = player.currentItem else { return }
        item.preferredMaximumResolution = quality?.maximumResolution ?? .zero
        // A little over the variant's declared peak, which AVPlayer compares with.
        item.preferredPeakBitRate = quality.map { Double($0.bitRate) * 1.02 } ?? 0
    }

    var playingVideoSize: CGSize? {
        guard let size = player.currentItem?.presentationSize, size.width > 0, size.height > 0 else { return nil }
        return size
    }

    func stop() {
        pictureInPicture?.stop()
        pictureInPicture = nil
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        lifecycleObservers.forEach(NotificationCenter.default.removeObserver)
        lifecycleObservers = []
        timeObserver = nil
        endObserver = nil
        previewGenerator?.cancelAllCGImageGeneration()
        previewGenerator = nil
        subtitleTrackObservation = nil
        externalPlaybackObservation = nil
        videoOutput = nil
        legibleGroup = nil
        player.replaceCurrentItem(with: nil)
    }

    func makeVideoView() -> UIView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.player = isVideoAttached ? player : nil
        videoView = view
        pictureInPicture = LayerPictureInPicture(layer: view.playerLayer)
        pictureInPicture?.onChange = { [weak self] possible, active in
            self?.onEvent?(.pictureInPicture(possible: possible, active: active))
        }
        return view
    }

    func updateVideoView(_ view: UIView, gravity: VideoGravity, size: CGSize) {
        (view as? PlayerLayerView)?.playerLayer.videoGravity = switch gravity {
        case .fit: .resizeAspect
        case .fill: .resizeAspectFill
        case .stretch: .resize
        }
    }

    /// Frames come from their own generator, not from the player, within a
    /// second of the position asked for (the nearest keyframe is much faster
    /// to decode than an exact frame).
    func previewImage(at seconds: Double, width: CGFloat) async -> CGImage? {
        guard let asset = player.currentItem?.asset else { return nil }
        let generator = previewGenerator ?? {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: width, height: width)
            generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 1)
            generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 1)
            previewGenerator = generator
            return generator
        }()
        return try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    func setPictureInPicture(_ active: Bool) {
        if active { pictureInPicture?.start() } else { pictureInPicture?.stop() }
    }

    /// A video composition whose compositor draws the subtitles into each
    /// frame. Only local files, whose subtitles the player draws (a
    /// stream's are drawn by AVPlayer into the layer already), and only
    /// pictures that are not rotated by the file.
    func burnSubtitles(_ burnIn: SubtitleBurnIn?, prepare: @escaping @MainActor (CGSize) -> Void) {
        burnInTask?.cancel()
        burnInTask = nil
        guard let item = player.currentItem else { return }
        guard let burnIn, (item.asset as? AVURLAsset)?.url.isFileURL == true else {
            if item.videoComposition != nil { item.videoComposition = nil }
            return
        }
        burnInTask = Task { [weak self] in
            guard let (composition, size) = await Self.burnInComposition(for: item.asset, burnIn: burnIn),
                  await Self.compositionPlays(composition, asset: item.asset, at: item.currentTime()) else { return }
            // Wait for the window to open (see `LayerPictureInPicture.hasStarted`).
            let deadline = ContinuousClock.now + .seconds(5)
            while self?.pictureInPicture?.isActive == true, self?.pictureInPicture?.hasStarted == false,
                  ContinuousClock.now < deadline, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard let self, !Task.isCancelled, player.currentItem === item else { return }
            let wasPlaying = player.rate > 0
            prepare(size)
            item.videoComposition = composition
            // The new composition can leave the player paused; it plays on.
            try? await Task.sleep(for: .milliseconds(300))
            if wasPlaying, player.rate == 0, player.currentItem === item, !Task.isCancelled { player.play() }
        }
    }

    /// Whether AVPlayer can show frames through `composition`, tried on a
    /// muted player of its own. An item whose composition AVPlayer cannot
    /// run fails for good and stops playing (the simulator runs none), so
    /// the playing item gets one only after this.
    static func compositionPlays(_ composition: AVVideoComposition, asset: AVAsset, at time: CMTime) async -> Bool {
        let item = AVPlayerItem(asset: asset)
        item.videoComposition = composition
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        defer { player.replaceCurrentItem(with: nil) }
        _ = await player.seek(to: time.isValid ? time : .zero, toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity)
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if item.status == .failed { return false }
            if item.status == .readyToPlay, output.hasNewPixelBuffer(forItemTime: item.currentTime()) { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    static func burnInComposition(for asset: AVAsset, burnIn: SubtitleBurnIn) async -> (AVVideoComposition, CGSize)? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform, frame) = try? await track.load(.naturalSize, .preferredTransform, .minFrameDuration),
              let duration = try? await asset.load(.duration),
              transform.isIdentity, size.width > 0, size.height > 0 else { return nil }
        var configuration = AVVideoComposition.Configuration()
        configuration.renderSize = size
        configuration.frameDuration = frame.isValid && frame.seconds > 0 ? frame : CMTime(value: 1, timescale: 30)
        configuration.customVideoCompositorClass = SubtitleCompositor.self
        configuration.instructions = [SubtitleCompositionInstruction(
            timeRange: CMTimeRange(start: .zero, duration: duration), trackID: track.trackID, burnIn: burnIn)]
        return (AVVideoComposition(configuration: configuration), size)
    }

    /// The exact frame at the playhead, at full size, from its own image
    /// generator. AVPlayer draws no subtitles (the player does), so there are
    /// none in it either way.
    func currentFrame(withSubtitles: Bool) async -> CGImage? {
        if let videoOutput {
            guard let buffer = videoOutput.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil)
            else { return nil }
            let image = CIImage(cvPixelBuffer: buffer)
            return CIContext().createCGImage(image, from: image.extent)
        }
        guard let asset = player.currentItem?.asset else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try? await generator.image(at: player.currentTime()).image
    }

    private func tick(_ time: CMTime) {
        let seconds = time.seconds
        onEvent?(.tick(time: seconds, isPlaying: player.timeControlStatus != .paused))
        if let item = player.currentItem, item.status == .failed {
            onEvent?(.failed(message: item.error?.localizedDescription ?? "Playback failed."))
        }
    }
}

/// A view whose backing layer is an AVPlayerLayer.
final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
