import Foundation
import Testing
import UIKit
@testable import LiquidPlayer

/// An engine with subtitle tracks: "text" ones whose cues it hands over,
/// and "drawn" ones it draws itself.
@MainActor
private final class SubtitleEngine: PlaybackEngine {
    var onEvent: ((PlaybackEvent) -> Void)?
    var shown: [[String]] = []
    var delays: [Double] = []
    var addedFiles: [URL] = []
    var acceptsFiles = false

    func load(_ url: URL) async throws -> Double { 60 }
    func play() {}
    func pause() {}
    func seek(to seconds: Double, precise: Bool) {}
    func seekPrecisely(to seconds: Double) async {}
    func setRate(_ rate: Float, applyNow: Bool) {}
    func stop() {}
    func makeVideoView() -> UIView { UIView() }
    func updateVideoView(_ view: UIView, gravity: VideoGravity, size: CGSize) {}

    func subtitleCues(for track: MediaTrack) async -> [SubtitleCue]? {
        track.id.hasPrefix("text") ? [SubtitleCue(start: 1, end: 5, text: "Embedded \(track.id)")] : nil
    }
    func showSubtitles(_ tracks: [MediaTrack]) { shown.append(tracks.map(\.id)) }
    func setSubtitleDelay(_ seconds: Double) { delays.append(seconds) }
    func addSubtitleFile(_ url: URL) -> Bool {
        addedFiles.append(url)
        return acceptsFiles
    }
}

@MainActor
@Suite("Subtitle choice and timing")
struct SubtitleControllerTests {
    private func subtitle(_ id: String, _ language: String) -> MediaTrack {
        MediaTrack(id: id, kind: .subtitle, language: language, codec: "Timed Text", isSelected: false)
    }

    /// A folder with a video and subtitle files beside it.
    private func folder(_ files: [String: String]) throws -> (URL, URL) {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let video = folder.appending(path: "Clip.mp4")
        try Data().write(to: video)
        for (name, text) in files { try Data(text.utf8).write(to: folder.appending(path: name)) }
        return (folder, video)
    }

    private func srt(_ text: String, from start: Int = 0, to end: Int = 10) -> String {
        "1\n00:00:\(String(format: "%02d", start)),000 --> 00:00:\(String(format: "%02d", end)),000\n\(text)\n"
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(100))
    }

    @Test func listsEmbeddedTracksThenFilesAndShowsNoneByDefault() async throws {
        let (folder, video) = try folder(["Clip.en.srt": srt("Hello")])
        defer { try? FileManager.default.removeItem(at: folder) }
        let subtitles = SubtitleController()
        let engine = SubtitleEngine()
        subtitles.engine = engine
        subtitles.loadSidecars(for: video)
        subtitles.engineTracksChanged([subtitle("text1", "fra")])
        await settle()

        #expect(subtitles.tracks.map(\.id) == ["embedded:text1", "file:Clip.en.srt"])
        #expect(subtitles.tracks.map { $0.languageName } == ["French", "English"])
        #expect(subtitles.primaryID == nil)
        #expect(engine.shown.last == [], "the engine is told to draw none")
    }

    /// Show Subtitle Files Automatically: a file beside the video shows
    /// with no language set.
    @Test func aFileBesideTheVideoShowsByItself() async throws {
        let (folder, video) = try folder(["Clip.srt": srt("Beside")])
        defer { try? FileManager.default.removeItem(at: folder) }
        let subtitles = SubtitleController()
        subtitles.engine = SubtitleEngine()
        subtitles.showsFilesAutomatically = true
        subtitles.loadSidecars(for: video)
        await settle()
        subtitles.playbackChanged(time: 2, playing: false, rate: 1)

        #expect(subtitles.primaryID == "file:Clip.srt")
        #expect(subtitles.primaryCues.map(\.text) == ["Beside"])
        #expect(subtitles.secondaryID == nil)
    }

    /// With a language set, a file in that language wins, a file named in
    /// another language waits for the menu, and an unnamed one shows.
    @Test func automaticFilesDeferToThePreferredLanguage() async throws {
        let (folder, video) = try folder(["Clip.fr.srt": srt("Bonjour"), "Clip.srt": srt("Unnamed"), "Clip.en.srt": srt("Hello")])
        defer { try? FileManager.default.removeItem(at: folder) }
        let preferred = SubtitleController()
        preferred.engine = SubtitleEngine()
        preferred.showsFilesAutomatically = true
        preferred.preferredLanguages = ["en"]
        preferred.loadSidecars(for: video)
        await settle()
        #expect(preferred.primaryID == "file:Clip.en.srt")

        try FileManager.default.removeItem(at: folder.appending(path: "Clip.en.srt"))
        let unnamed = SubtitleController()
        unnamed.engine = SubtitleEngine()
        unnamed.showsFilesAutomatically = true
        unnamed.preferredLanguages = ["en"]
        unnamed.loadSidecars(for: video)
        await settle()
        #expect(unnamed.primaryID == "file:Clip.srt")

        try FileManager.default.removeItem(at: folder.appending(path: "Clip.srt"))
        let other = SubtitleController()
        other.engine = SubtitleEngine()
        other.showsFilesAutomatically = true
        other.preferredLanguages = ["en"]
        other.loadSidecars(for: video)
        await settle()
        #expect(other.primaryID == nil, "a French file waits while English is preferred")
        #expect(other.tracks.map(\.id) == ["file:Clip.fr.srt"], "but is in the menu")
    }

    @Test func thePreferredLanguagePicksTheFirstAndSecondTracks() async throws {
        let (folder, video) = try folder(["Clip.en.srt": srt("Hello"), "Clip.de.srt": srt("Hallo")])
        defer { try? FileManager.default.removeItem(at: folder) }
        let subtitles = SubtitleController()
        subtitles.engine = SubtitleEngine()
        subtitles.preferredLanguages = ["de-DE", "en"]
        subtitles.secondLanguage = "en"
        subtitles.loadSidecars(for: video)
        await settle()
        subtitles.playbackChanged(time: 2, playing: false, rate: 1)

        #expect(subtitles.primaryID == "file:Clip.de.srt")
        #expect(subtitles.secondaryID == "file:Clip.en.srt")
        #expect(subtitles.primaryCues.map(\.text) == ["Hallo"])
        #expect(subtitles.secondaryCues.map(\.text) == ["Hello"])

        // Tracks that arrive later do not change the choice once it is met.
        subtitles.engineTracksChanged([subtitle("text1", "deu")])
        await settle()
        #expect(subtitles.primaryID == "file:Clip.de.srt")
    }

    @Test func embeddedTextCuesComeFromTheEngine() async throws {
        let subtitles = SubtitleController()
        let engine = SubtitleEngine()
        subtitles.engine = engine
        subtitles.engineTracksChanged([subtitle("text1", "eng"), subtitle("drawn1", "jpn")])
        await subtitles.select("embedded:text1", slot: .primary)
        subtitles.playbackChanged(time: 2, playing: false, rate: 1)

        #expect(subtitles.primaryCues.map(\.text) == ["Embedded text1"])
        #expect(subtitles.isDrawnByPlayer("embedded:text1"))
        #expect(engine.shown.last == [])
    }

    @Test func tracksOnlyTheEngineReadsAreDrawnByIt() async throws {
        let subtitles = SubtitleController()
        let engine = SubtitleEngine()
        subtitles.engine = engine
        subtitles.engineTracksChanged([subtitle("text1", "eng"), subtitle("drawn1", "jpn"), subtitle("drawn2", "kor")])
        await subtitles.select("embedded:drawn1", slot: .primary)
        await subtitles.select("embedded:drawn2", slot: .secondary)

        #expect(!subtitles.isDrawnByPlayer("embedded:drawn1"))
        #expect(subtitles.primaryCues.isEmpty)
        #expect(engine.shown.last == ["drawn1", "drawn2"])
        subtitles.adjustDelay(by: 0.5, slot: .primary)
        #expect(engine.delays.last == 0.5)
        await subtitles.select(nil, slot: .primary)
        #expect(engine.shown.last == ["drawn2"])
    }

    @Test func eachSlotHasItsOwnDelay() async throws {
        let (folder, video) = try folder(["Clip.en.srt": srt("Hello", from: 2, to: 4), "Clip.fr.srt": srt("Bonjour", from: 2, to: 4)])
        defer { try? FileManager.default.removeItem(at: folder) }
        let subtitles = SubtitleController()
        subtitles.loadSidecars(for: video)
        await subtitles.select("file:Clip.en.srt", slot: .primary)
        await subtitles.select("file:Clip.fr.srt", slot: .secondary)

        subtitles.playbackChanged(time: 1.5, playing: false, rate: 1)
        #expect(subtitles.primaryCues.isEmpty && subtitles.secondaryCues.isEmpty)

        // Earlier by 0.6 s: the English cue now covers 1.4..3.4.
        subtitles.adjustDelay(by: -0.5, slot: .primary)
        subtitles.adjustDelay(by: -0.1, slot: .primary)
        #expect(subtitles.primaryDelay == -0.6)
        #expect(subtitles.primaryCues.map(\.text) == ["Hello"])
        #expect(subtitles.secondaryCues.isEmpty)

        // Later by 1 s: the French cue covers 3..5.
        subtitles.setDelay(1, slot: .secondary)
        subtitles.playbackChanged(time: 4.5, playing: false, rate: 1)
        #expect(subtitles.primaryCues.isEmpty)
        #expect(subtitles.secondaryCues.map(\.text) == ["Bonjour"])
    }

    @Test func choosingTheOtherSlotsTrackMovesIt() async throws {
        let (folder, video) = try folder(["Clip.en.srt": srt("Hello")])
        defer { try? FileManager.default.removeItem(at: folder) }
        let subtitles = SubtitleController()
        subtitles.loadSidecars(for: video)
        await subtitles.select("file:Clip.en.srt", slot: .primary)
        await subtitles.select("file:Clip.en.srt", slot: .secondary)
        #expect(subtitles.primaryID == nil)
        #expect(subtitles.secondaryID == "file:Clip.en.srt")
    }

    @Test func cuesChangeOnTimeBetweenUpdates() async throws {
        let (folder, video) = try folder(["Clip.en.srt": "1\n00:00:00,000 --> 00:00:00,300\nFirst\n\n2\n00:00:00,300 --> 00:00:09,000\nSecond\n"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let subtitles = SubtitleController()
        subtitles.loadSidecars(for: video)
        await subtitles.select("file:Clip.en.srt", slot: .primary)
        subtitles.playbackChanged(time: 0.1, playing: true, rate: 1)
        #expect(subtitles.primaryCues.map(\.text) == ["First"])
        // No further update from the engine: the controller's own timer
        // switches the cue at 0.3 s. Wait for it rather than sleeping a fixed
        // 0.4 s: with the other suites running, the main thread can be busy
        // for seconds, and the test's wake-up can then run before the
        // overdue timer. A controller without the timer still fails.
        let deadline = ContinuousClock.now + .seconds(5)
        while subtitles.primaryCues.map(\.text) != ["Second"], ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(subtitles.primaryCues.map(\.text) == ["Second"])
        subtitles.stop()
    }

    @Test func unreadableFilesSayWhy() async throws {
        let (folder, video) = try folder(["Clip.en.srt": "not subtitles at all"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let subtitles = SubtitleController()
        subtitles.loadSidecars(for: video)
        await subtitles.select("file:Clip.en.srt", slot: .primary)
        #expect(subtitles.errorMessage?.contains("Clip.en.srt") == true)
        #expect(subtitles.primaryCues.isEmpty)
    }

    @Test func pickedFilesAreCopiedBesideTheVideoAndShown() async throws {
        let (folder, video) = try folder([:])
        defer { try? FileManager.default.removeItem(at: folder) }
        let picked = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)-italian.srt")
        try Data(srt("Ciao").utf8).write(to: picked)
        defer { try? FileManager.default.removeItem(at: picked) }

        let subtitles = SubtitleController()
        await subtitles.addFile(picked, video: video)
        subtitles.playbackChanged(time: 1, playing: false, rate: 1)
        let kept = folder.appending(path: "Clip.\(picked.lastPathComponent)")
        #expect(FileManager.default.fileExists(atPath: kept.path(percentEncoded: false)))
        #expect(subtitles.primaryID == "file:\(kept.lastPathComponent)")
        #expect(subtitles.primaryCues.map(\.text) == ["Ciao"])
    }

    @Test func pictureSubtitlesGoToTheEngineOrAreRefused() async throws {
        let (folder, video) = try folder([:])
        defer { try? FileManager.default.removeItem(at: folder) }
        let picked = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).sup")
        try Data("PG".utf8).write(to: picked)
        defer { try? FileManager.default.removeItem(at: picked) }

        let subtitles = SubtitleController()
        let engine = SubtitleEngine()
        subtitles.engine = engine
        await subtitles.addFile(picked, video: video)
        #expect(engine.addedFiles.count == 1)
        #expect(subtitles.errorMessage?.contains("PGS") == true, "AVFoundation videos cannot show them")

        subtitles.errorMessage = nil
        engine.acceptsFiles = true
        let second = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).sup")
        try Data("PG".utf8).write(to: second)
        defer { try? FileManager.default.removeItem(at: second) }
        await subtitles.addFile(second, video: video)
        #expect(subtitles.errorMessage == nil)
        #expect(subtitles.tracks.isEmpty, "libVLC lists it among its own tracks")
    }
}
