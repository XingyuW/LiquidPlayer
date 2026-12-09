import Foundation
import Observation

/// The video's subtitle tracks and the two that may be showing, each with
/// its own timing. Text subtitles are drawn by the player from their cues;
/// tracks only the engine can read (libVLC's, and picture-based ones) are
/// drawn by the engine.
@MainActor
@Observable
final class SubtitleController {
    enum Slot: CaseIterable {
        case primary
        case secondary
    }

    /// Embedded tracks as the engine reports them, then files beside the video.
    private(set) var tracks: [SubtitleTrack] = []
    private(set) var primaryID: String?
    private(set) var secondaryID: String?
    /// Seconds the cues are shown late (negative: early), per slot.
    private(set) var primaryDelay: Double = 0
    private(set) var secondaryDelay: Double = 0
    /// The cues to draw now.
    private(set) var primaryCues: [SubtitleCue] = []
    private(set) var secondaryCues: [SubtitleCue] = []
    /// Set when a subtitle file could not be read or shown.
    var errorMessage: String?

    /// Languages to choose the first track by when tracks appear, best
    /// first; empty shows none until one is chosen.
    var preferredLanguages: [String] = []
    /// A language for a second track shown with the first.
    var secondLanguage: String?
    /// Shows a subtitle file found beside the video when no track in a
    /// preferred language is showing (Show Subtitle Files Automatically).
    var showsFilesAutomatically = false
    /// The size of the subtitles the engine draws, from the Size setting.
    @ObservationIgnored var engineScale: Double = 1 {
        didSet { if engineScale != oldValue { applyToEngine() } }
    }

    /// The engine playing, for the tracks only it can read and draw.
    @ObservationIgnored var engine: (any PlaybackEngine)? {
        didSet { if engine !== oldValue { engineTrackIDs = []; applyToEngine() } }
    }

    @ObservationIgnored private var engineTracks: [String: MediaTrack] = [:]
    @ObservationIgnored private var engineTrackIDs: [String] = []
    /// Cues read so far, by track; tracks the engine draws have none.
    @ObservationIgnored private var cues: [String: [SubtitleCue]] = [:]
    @ObservationIgnored private var drawnByEngine: Set<String> = []
    /// True once the user picks a track, after which the preferences no
    /// longer change the choice.
    @ObservationIgnored private var userChose = false
    @ObservationIgnored private var preferenceMet = (primary: false, secondary: false)

    @ObservationIgnored private var clock = (time: 0.0, date: Date(), playing: false, rate: 1.0)
    @ObservationIgnored private var timer: Timer?

    func id(for slot: Slot) -> String? { slot == .primary ? primaryID : secondaryID }

    /// The main subtitle track with all its cues and its delay, for a Cast
    /// receiver to draw. Nil when none is chosen, or only the engine can
    /// read the chosen one.
    var primaryTrackCues: (track: SubtitleTrack, cues: [SubtitleCue], delay: Double)? {
        guard let id = primaryID, let track = track(for: .primary), let list = cues[id] else { return nil }
        return (track, list, primaryDelay)
    }
    func delay(for slot: Slot) -> Double { slot == .primary ? primaryDelay : secondaryDelay }

    /// The tracks showing, first then second, as an engine can draw them
    /// itself, and the first one's delay (an engine has one for both).
    var showingSources: (sources: [SubtitleTrack.Source], delay: Double) {
        let showing = Slot.allCases.compactMap { slot in
            id(for: slot).flatMap { id in tracks.first { $0.id == id } }.map { (slot, $0.source) }
        }
        return (showing.map(\.1), showing.first.map { delay(for: $0.0) } ?? 0)
    }
    /// Every cue of the track in `slot` that the player draws, without the
    /// slot's delay; empty for none, or for one the engine draws.
    func allCues(for slot: Slot) -> [SubtitleCue] { id(for: slot).flatMap { cues[$0] } ?? [] }
    func track(for slot: Slot) -> SubtitleTrack? { id(for: slot).flatMap { id in tracks.first { $0.id == id } } }

    /// Whether the player draws the track (true) or leaves it to the engine.
    func isDrawnByPlayer(_ id: String) -> Bool { !drawnByEngine.contains(id) }

    /// The number shown for unnamed tracks, from 1.
    func number(of track: SubtitleTrack) -> Int { (tracks.firstIndex(of: track) ?? 0) + 1 }

    // MARK: Tracks

    /// The engine's subtitle tracks, as it reports them.
    func engineTracksChanged(_ list: [MediaTrack]) {
        engineTracks = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let embedded = list.map(SubtitleTrack.init(embedded:))
        let files = tracks.filter { if case .file = $0.source { true } else { false } }
        tracks = embedded + files
        engineTrackIDs = list.map(\.id)
        // libVLC turns on a file's default track by itself; the player's
        // choice wins.
        applyToEngine()
        applyPreferences()
    }

    /// Lists the subtitle files beside `video`.
    func loadSidecars(for video: URL) {
        for file in SubtitleFiles.sidecars(of: video) {
            addFileTrack(file, video: video)
        }
        applyPreferences()
    }

    @discardableResult
    private func addFileTrack(_ file: URL, video: URL) -> SubtitleTrack? {
        let (language, name) = SubtitleFiles.describe(file, video: video)
        let format = SubtitleFiles.isBitmap(file) ? (file.pathExtension.lowercased() == "sup" ? "PGS" : "VobSub") : nil
        let track = SubtitleTrack(file: file, name: name, language: language,
                                  format: format ?? Self.formatGuess(file.pathExtension))
        guard !tracks.contains(where: { $0.id == track.id }) else { return nil }
        if format != nil {
            // Pictures: only libVLC can show them, as one of its own tracks.
            guard engine?.addSubtitleFile(file) == true else { return nil }
            return nil
        }
        tracks.append(track)
        return track
    }

    /// Adds a subtitle file the user picked, keeping a copy beside the video
    /// so it is found next time, and shows it.
    func addFile(_ picked: URL, video: URL) async {
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let destination = SubtitleFiles.destination(for: picked, video: video)
        do {
            try FileManager.default.copyItem(at: picked, to: destination)
        } catch {
            errorMessage = "Couldn’t add “\(picked.lastPathComponent)”: \(error.localizedDescription)"
            return
        }
        if SubtitleFiles.isBitmap(destination) {
            if engine?.addSubtitleFile(destination) != true {
                errorMessage = "Picture-based subtitles (PGS and VobSub) can be shown only in videos played by VLC: MKV, AVI and similar files."
            }
            return
        }
        guard let track = addFileTrack(destination, video: video) else { return }
        await select(track.id, slot: .primary)
    }

    private static func formatGuess(_ ext: String) -> String? {
        switch ext.lowercased() {
        case "srt": "SRT"
        case "vtt", "webvtt": "WebVTT"
        case "ass": "ASS"
        case "ssa": "SSA"
        case "smi", "sami": "SAMI"
        case "ttml", "dfxp", "xml": "Timed Text"
        case "mpl", "mpl2": "MPL2"
        case "sub": "MicroDVD"
        case "txt", "tmp": "Text"
        default: nil
        }
    }

    // MARK: Choosing

    /// Shows `id` in `slot`, or nothing for nil. A track already showing in
    /// the other slot moves to this one.
    func select(_ id: String?, slot: Slot) async {
        userChose = true
        await show(id, slot: slot)
    }

    private func show(_ id: String?, slot: Slot) async {
        if let id, id == self.id(for: slot == .primary ? .secondary : .primary) {
            setID(nil, slot: slot == .primary ? .secondary : .primary)
        }
        setID(id, slot: slot)
        if let id { await loadCues(for: id) }
        // Another choice may have been made while the cues loaded.
        guard self.id(for: slot) == id else { return }
        applyToEngine()
        refresh()
    }

    private func setID(_ id: String?, slot: Slot) {
        switch slot {
        case .primary: primaryID = id
        case .secondary: secondaryID = id
        }
    }

    private func loadCues(for id: String) async {
        guard cues[id] == nil, !drawnByEngine.contains(id), let track = tracks.first(where: { $0.id == id }) else { return }
        switch track.source {
        case let .file(url):
            let result = await Task.detached(priority: .userInitiated) {
                Result { try SubtitleParser.parse(Data(contentsOf: url), fileExtension: url.pathExtension) }
            }.value
            switch result {
            case let .success(document):
                cues[id] = document.cues
                if let index = tracks.firstIndex(where: { $0.id == id }) { tracks[index].format = document.format.rawValue }
            case .failure:
                cues[id] = []
                errorMessage = "“\(url.lastPathComponent)” isn’t a subtitle file Liquid Player can read."
            }
        case let .embedded(engineID):
            guard let mediaTrack = engineTracks[engineID] else { return }
            if let list = await engine?.subtitleCues(for: mediaTrack) {
                cues[id] = list
            } else {
                drawnByEngine.insert(id)
            }
        }
    }

    /// The preferred languages pick the first track (and a second one)
    /// until the user chooses, as tracks become known.
    private func applyPreferences() {
        guard !userChose else { return }
        let available = tracks.map { track in
            MediaTrack(id: track.id, kind: .subtitle, name: track.name, language: track.language, isSelected: false)
        }
        if !preferenceMet.primary, let match = TrackLanguage.preferredTrack(available, preferred: preferredLanguages) {
            preferenceMet.primary = true
            Task { await show(match.id, slot: .primary) }
        }
        if !preferenceMet.primary, showsFilesAutomatically, let file = automaticFile() {
            preferenceMet.primary = true
            Task { await show(file.id, slot: .primary) }
        }
        if preferenceMet.primary, !preferenceMet.secondary, let second = secondLanguage,
           let match = TrackLanguage.preferredTrack(available.filter { $0.id != primaryID }, preferred: [second]) {
            preferenceMet.secondary = true
            Task { await show(match.id, slot: .secondary) }
        }
    }

    /// The subtitle file beside the video to show by itself. With a
    /// preferred language set, a file named in another language is left for
    /// the menu (the video's own track in that language may come later);
    /// one with no language in its name is shown. Among several, the one in
    /// the device's language comes first, then the first by name.
    private func automaticFile() -> MediaTrack? {
        let files = tracks.filter { if case .file = $0.source { true } else { false } }
            .filter { preferredLanguages.isEmpty || $0.language == nil }
            .map { MediaTrack(id: $0.id, kind: .subtitle, name: $0.name, language: $0.language, isSelected: false) }
        return TrackLanguage.preferredTrack(files, preferred: Locale.preferredLanguages) ?? files.first
    }

    // MARK: Timing

    func adjustDelay(by seconds: Double, slot: Slot) {
        setDelay(delay(for: slot) + seconds, slot: slot)
    }

    func setDelay(_ seconds: Double, slot: Slot) {
        let rounded = (seconds * 10).rounded() / 10
        switch slot {
        case .primary: primaryDelay = rounded
        case .secondary: secondaryDelay = rounded
        }
        applyToEngine()
        refresh()
    }

    /// The playhead as the controller last saw it. Between updates the
    /// time is worked out from the clock, so cues change on time rather
    /// than at the engines' four updates a second.
    func playbackChanged(time: Double, playing: Bool, rate: Double) {
        clock = (time, Date(), playing, rate)
        refresh()
    }

    private var now: Double {
        clock.playing ? clock.time + Date().timeIntervalSince(clock.date) * clock.rate : clock.time
    }

    private func refresh() {
        timer?.invalidate()
        timer = nil
        let time = now
        var next: Double?
        for slot in Slot.allCases {
            let list = id(for: slot).flatMap { cues[$0] } ?? []
            let delay = delay(for: slot)
            let showing = list.showing(at: time - delay)
            switch slot {
            case .primary: if primaryCues != showing { primaryCues = showing }
            case .secondary: if secondaryCues != showing { secondaryCues = showing }
            }
            if let change = list.nextChange(after: time - delay).map({ $0 + delay }) {
                next = min(next ?? change, change)
            }
        }
        guard clock.playing, clock.rate > 0, let next else { return }
        let timer = Timer(timeInterval: max((next - time) / clock.rate, 0.01), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: Engine

    /// Tells the engine which of its tracks to draw, and their timing and size.
    private func applyToEngine() {
        guard let engine else { return }
        let drawn = Slot.allCases.compactMap { slot -> MediaTrack? in
            guard let id = id(for: slot), drawnByEngine.contains(id),
                  case let .embedded(engineID)? = tracks.first(where: { $0.id == id })?.source else { return nil }
            return engineTracks[engineID]
        }
        engine.showSubtitles(drawn)
        engine.setSubtitleScale(engineScale)
        let delaySlot: Slot = primaryID.map(drawnByEngine.contains) == true ? .primary : .secondary
        engine.setSubtitleDelay(delay(for: delaySlot))
    }
}
