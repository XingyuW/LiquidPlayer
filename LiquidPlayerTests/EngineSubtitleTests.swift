import AVFoundation
import Foundation
import Testing
@testable import LiquidPlayer

/// Both engines with a generated MP4 holding two 3GPP Timed Text subtitle
/// tracks (English and French), and the sample formats read directly.
@MainActor
@Suite("Engine subtitles", .serialized)
struct EngineSubtitleTests {
    private let subtitles = [
        DebugTestHooks.TestSubtitles(language: "eng", cues: [("One", 0, 2), ("Two", 3, 4)]),
        DebugTestHooks.TestSubtitles(language: "fra", cues: [("Un", 1, 4)]),
    ]

    private func makeClip() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "EngineSubtitleTests-\(UUID().uuidString).mp4")
        try DebugTestHooks.writeVideo(to: url, seconds: 4, type: .mp4, seed: 0,
                                      audio: [DebugTestHooks.TestAudio(language: "eng")], subtitles: subtitles)
        return url
    }

    private func waitForSubtitles(_ engine: some PlaybackEngine, count: Int) async -> [MediaTrack] {
        var latest: [MediaTrack] = []
        engine.onEvent = { if case let .tracksChanged(list) = $0 { latest = list } }
        let deadline = ContinuousClock.now + .seconds(8)
        while latest.filter({ $0.kind == .subtitle }).count < count, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return latest.filter { $0.kind == .subtitle }
    }

    @Test func avFoundationListsTextTracksAndReadsTheirCues() async throws {
        let url = try makeClip()
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = AVFoundationEngine()
        let tracksTask = Task { await waitForSubtitles(engine, count: 2) }
        _ = try await engine.load(url)
        let tracks = await tracksTask.value

        #expect(tracks.map { TrackLanguage.normalized($0.language) } == ["en", "fr"])
        #expect(tracks.map(\.codec) == ["Timed Text", "Timed Text"])
        let english = try #require(await engine.subtitleCues(for: tracks[0]))
        #expect(english == [SubtitleCue(start: 0, end: 2, text: "One"), SubtitleCue(start: 3, end: 4, text: "Two")])
        let french = try #require(await engine.subtitleCues(for: tracks[1]))
        #expect(french == [SubtitleCue(start: 1, end: 4, text: "Un")])

        // AVPlayer itself draws none (the player does): the item's subtitle
        // tracks are turned off once it lists them.
        let item = try #require(engine.player.currentItem)
        let deadline = ContinuousClock.now + .seconds(3)
        while item.tracks.isEmpty, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .milliseconds(100))
        let itemSubtitles = item.tracks.filter { $0.assetTrack?.mediaType == .subtitle }
        #expect(itemSubtitles.count == 2)
        #expect(itemSubtitles.allSatisfy { !$0.isEnabled })
        if let legible = try await item.asset.loadMediaSelectionGroup(for: .legible) {
            #expect(item.currentMediaSelection.selectedMediaOption(in: legible) == nil)
        }

        let frame = try #require(await engine.currentFrame(withSubtitles: true))
        #expect(frame.width == 320 && frame.height == 180, "the screenshot is at the video's own size")
        engine.stop()
    }

    @Test func vlcListsTextTracksAndDrawsTheOnesAskedFor() async throws {
        let url = try makeClip()
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = VLCKitEngine()
        _ = engine.makeVideoView()
        _ = try await engine.load(url)
        let tracksTask = Task { await waitForSubtitles(engine, count: 2) }
        engine.play()
        let tracks = await tracksTask.value

        #expect(tracks.map { TrackLanguage.normalized($0.language) } == ["en", "fr"])
        #expect(tracks.map(\.codec) == ["Timed Text", "Timed Text"])
        // libVLC reads them; the player cannot, so libVLC draws them.
        #expect(await engine.subtitleCues(for: tracks[0]) == nil)

        func waitForSelection(_ ids: [String]) async -> [String] {
            let deadline = ContinuousClock.now + .seconds(3)
            while engine.selectedSubtitleIDs != ids, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            return engine.selectedSubtitleIDs
        }
        engine.showSubtitles([tracks[1]])
        #expect(await waitForSelection([tracks[1].id]) == [tracks[1].id])
        engine.showSubtitles([])
        #expect(await waitForSelection([]) == [])
        engine.stop()
    }

    @Test func vlcKeepsThePlayersChoiceWhenItOpensTheFileAgain() async throws {
        let url = try makeClip()
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = VLCKitEngine()
        _ = engine.makeVideoView()
        _ = try await engine.load(url)
        var ended = false
        var latest: [MediaTrack] = []
        engine.onEvent = { event in
            switch event {
            case let .tracksChanged(list): latest = list
            case .reachedEnd: ended = true
            default: break
            }
        }
        engine.play()
        var deadline = ContinuousClock.now + .seconds(8)
        while latest.filter({ $0.kind == .subtitle }).count < 2, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        let french = try #require(latest.first { $0.kind == .subtitle && TrackLanguage.normalized($0.language) == "fr" })
        engine.showSubtitles([french])
        engine.seek(to: 3.5, precise: true)
        deadline = ContinuousClock.now + .seconds(8)
        while !ended, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(ended)

        // Playing again opens the file again, and libVLC turns on whichever
        // track it would by itself.
        engine.play()
        deadline = ContinuousClock.now + .seconds(4)
        var selections: [[String]] = []
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
            selections.append(engine.selectedSubtitleIDs)
        }
        #expect(selections.last == [french.id])
        engine.stop()
    }

    @Test func vlcTextIsScaledFromTheShorterSide() {
        let engine = VLCKitEngine()
        let view = engine.makeVideoView()
        engine.setSubtitleScale(1.2)
        #expect(abs(engine.subtitleFontScale - 1.2) < 0.001)
        engine.updateVideoView(view, gravity: .fit, size: CGSize(width: 300, height: 600))
        #expect(abs(engine.subtitleFontScale - 0.6) < 0.001, "portrait: libVLC sizes text from the height")
        engine.updateVideoView(view, gravity: .fit, size: CGSize(width: 600, height: 300))
        #expect(abs(engine.subtitleFontScale - 1.2) < 0.001)
    }

    @Test func vlcSubtitleCodecNames() {
        func vlc(_ text: String) -> UInt32 { text.utf8.reversed().reduce(0) { $0 << 8 | UInt32($1) } }
        #expect(VLCKitEngine.codecName(vlcFourCC: vlc("subt")) == "Text")
        #expect(VLCKitEngine.codecName(vlcFourCC: vlc("ssa ")) == "ASS")
        #expect(VLCKitEngine.codecName(vlcFourCC: vlc("bdpg")) == "PGS")
        #expect(VLCKitEngine.codecName(vlcFourCC: vlc("spu ")) == "VobSub")
        #expect(VLCKitEngine.codecName(vlcFourCC: vlc("dvbs")) == "DVB")
    }

    // MARK: Sample formats

    private func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
        withUnsafeBytes(of: UInt32(8 + body.count).bigEndian, Array.init) + Array(type.utf8) + body
    }

    @Test func timedTextStyleBoxesGiveItalicBoldAndColour() {
        let text = Array("Hi there you".utf8)
        // Two records: "there" (characters 3..<8) italic and red, "you" bold.
        let records: [UInt8] = [0, 3, 0, 8, 0, 1, 2, 18, 0xFF, 0, 0, 0xFF,
                                0, 9, 0, 12, 0, 1, 1, 18, 0xFF, 0xFF, 0xFF, 0xFF]
        let data = Data([0, UInt8(text.count)] + text + box("styl", [0, 2] + records))
        let runs = EmbeddedSubtitleReader.timedTextRuns(data)
        #expect(runs == [
            SubtitleCue.Run(text: "Hi "),
            SubtitleCue.Run(text: "there", isItalic: true, color: 0xFF0000),
            SubtitleCue.Run(text: " "),
            SubtitleCue.Run(text: "you", isBold: true),
        ])
        #expect(EmbeddedSubtitleReader.timedTextRuns(Data([0, 0])).isEmpty, "an empty sample is a gap")
    }

    @Test func webVTTInMP4Samples() {
        let cue = box("vttc", box("sttg", Array("line:0".utf8)) + box("payl", Array("<i>Top</i> line".utf8)))
        let cues = EmbeddedSubtitleReader.webVTTCues(Data(cue + box("vtte", [])))
        #expect(cues.count == 1)
        #expect(cues.first?.runs == [SubtitleCue.Run(text: "Top", isItalic: true), SubtitleCue.Run(text: " line")])
        #expect(cues.first?.placement == .top)
        #expect(EmbeddedSubtitleReader.webVTTCues(Data(box("vtte", []))).isEmpty)
    }
}
