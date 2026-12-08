import AVFoundation
import Foundation
import Testing
@testable import LiquidPlayer

/// Both engines list and switch the tracks of generated files: an English
/// stereo track and a Japanese 5.1 one, written as alternatives (the
/// English one the default), and a lossless one.
@MainActor
@Suite("Engine tracks", .serialized)
struct EngineTrackTests {
    private func makeClip(_ type: AVFileType = .mp4, audio: [DebugTestHooks.TestAudio]) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "EngineTrackTests-\(UUID().uuidString).\(type == .mov ? "mov" : "mp4")")
        try DebugTestHooks.writeVideo(to: url, seconds: 4, type: type, seed: 0, audio: audio)
        return url
    }

    private let twoLanguages = [
        DebugTestHooks.TestAudio(language: "eng", channels: 2, frequency: 440),
        DebugTestHooks.TestAudio(language: "jpn", channels: 6, frequency: 660),
    ]

    private func waitForTracks(_ engine: some PlaybackEngine, audioCount: Int) async -> [MediaTrack] {
        var latest: [MediaTrack] = []
        engine.onEvent = { if case let .tracksChanged(list) = $0 { latest = list } }
        let deadline = ContinuousClock.now + .seconds(8)
        while latest.filter({ $0.kind == .audio }).count < audioCount, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return latest
    }

    @Test func avFoundationListsAndSwitchesLanguages() async throws {
        let url = try makeClip(audio: twoLanguages)
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = AVFoundationEngine()
        let tracksTask = Task { await waitForTracks(engine, audioCount: 2) }
        _ = try await engine.load(url)
        let tracks = await tracksTask.value
        let audio = tracks.filter { $0.kind == .audio }

        #expect(audio.map { TrackLanguage.normalized($0.language) } == ["en", "ja"])
        #expect(audio.map(\.channels) == [2, 6])
        #expect(audio.map(\.codec) == ["AAC", "AAC"])
        #expect(audio.map(\.isSelected) == [true, false], "the file's default plays first")
        #expect(tracks.filter { $0.kind == .video }.count == 1)

        engine.selectTrack(audio[1])
        let item = try #require(engine.player.currentItem)
        let group = try #require(try await item.asset.loadMediaSelectionGroup(for: .audible))
        #expect(item.currentMediaSelection.selectedMediaOption(in: group) == group.options[1])
        engine.stop()
    }

    @Test func avFoundationPlaysLosslessAudio() async throws {
        let url = try makeClip(.mov, audio: [DebugTestHooks.TestAudio(language: "eng", channels: 2, format: kAudioFormatAppleLossless)])
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = AVFoundationEngine()
        let tracksTask = Task { await waitForTracks(engine, audioCount: 1) }
        let duration = try await engine.load(url)
        #expect(abs(duration - 4) < 0.5)
        let audio = await tracksTask.value.filter { $0.kind == .audio }
        #expect(audio.map(\.codec) == ["ALAC"])
        #expect(audio.map(\.channels) == [2])
        engine.stop()
    }

    @Test func avFoundationReadsSevenPointOne() async throws {
        let url = try makeClip(audio: [DebugTestHooks.TestAudio(language: "eng", channels: 8)])
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = AVFoundationEngine()
        let tracksTask = Task { await waitForTracks(engine, audioCount: 1) }
        _ = try await engine.load(url)
        let audio = await tracksTask.value.filter { $0.kind == .audio }
        #expect(audio.first?.channelDescription == "7.1")
        engine.stop()
    }

    @Test func vlcCodecNamesMatchTheAVFoundationEngine() {
        // libVLC's four-character codes keep the first character in the lowest byte.
        func vlc(_ text: String) -> UInt32 {
            text.utf8.reversed().reduce(0) { $0 << 8 | UInt32($1) }
        }
        #expect(VLCKitEngine.codecName(vlcFourCC: vlc("mp4a")) == "AAC")
        #expect(VLCKitEngine.codecName(vlcFourCC: vlc("a52 ")) == "Dolby Digital")
        #expect(VLCKitEngine.codecName(vlcFourCC: vlc("eac3")) == "Dolby Digital Plus")
        #expect(VLCKitEngine.codecName(vlcFourCC: vlc("h264")) == "H.264")
        #expect(VLCKitEngine.codecName(vlcFourCC: vlc("zzzz")) == nil)
    }

    @Test func vlcTrackTitlesDropTheLanguageSuffix() {
        #expect(VLCKitEngine.trackTitle("Track 1 - [English]") == "Track 1")
        #expect(VLCKitEngine.trackTitle("Japanese Dub - [Japanese]") == "Japanese Dub")
        #expect(VLCKitEngine.trackTitle("Commentary") == "Commentary")
        #expect(VLCKitEngine.trackTitle("") == nil)
    }

    @Test func vlcListsAndSwitchesLanguages() async throws {
        let url = try makeClip(audio: twoLanguages)
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = VLCKitEngine()
        _ = engine.makeVideoView()
        _ = try await engine.load(url)
        let tracksTask = Task { await waitForTracks(engine, audioCount: 2) }
        engine.play()
        let tracks = await tracksTask.value
        let audio = tracks.filter { $0.kind == .audio }

        #expect(audio.map { TrackLanguage.normalized($0.language) } == ["en", "ja"])
        // libVLC takes AAC's channel count in MP4 from the container, which
        // says 2 even for 5.1 (it is still 2 after decoding starts), so only
        // the stereo track's count is checked here. libVLC plays MP4 only as
        // the fallback engine; MKV, its usual format, stores the real count.
        #expect(audio.first?.channels == 2)
        #expect(audio.map(\.codec) == ["AAC", "AAC"])
        #expect(audio.map(\.name) == ["Track 1", "Track 2"])
        #expect(audio.map { $0.title(number: 1) } == audio.map { $0.languageName ?? "" })
        #expect(audio.first?.isSelected == true)

        let japanese = try #require(audio.last)
        engine.selectTrack(japanese)
        let deadline = ContinuousClock.now + .seconds(3)
        while !engine.selectedTrackIDs.contains(japanese.id), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        #expect(engine.selectedTrackIDs.contains(japanese.id))
        #expect(!engine.selectedTrackIDs.contains(audio[0].id))
        engine.stop()
    }
}
