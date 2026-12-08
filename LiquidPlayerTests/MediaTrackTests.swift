import Foundation
import Testing
@testable import LiquidPlayer

@Suite("Track languages and titles")
struct MediaTrackTests {
    @Test("Languages as files store them", arguments: [
        ("eng", "en"), ("en", "en"), ("en-US", "en"), ("jpn", "ja"), ("ger", "de"), ("deu", "de"),
        ("fre", "fr"), ("chi", "zh"), ("zh-Hant", "zh"), ("English", "en"), ("Japanese", "ja"),
    ])
    func normalizes(stored: String, expected: String) {
        #expect(TrackLanguage.normalized(stored) == expected)
    }

    @Test("No language", arguments: [nil, "", "  ", "und", "UND", "mul", "zxx", "Klingonish"] as [String?])
    func noLanguage(stored: String?) {
        #expect(TrackLanguage.normalized(stored) == nil)
    }

    private func audio(_ id: String, _ language: String?, selected: Bool = false) -> MediaTrack {
        MediaTrack(id: id, kind: .audio, language: language, isSelected: selected)
    }

    @Test func picksTheFirstPreferredLanguageAnyTrackHas() {
        let tracks = [audio("1", "eng", selected: true), audio("2", "jpn"), audio("3", "fre")]
        #expect(TrackLanguage.preferredTrack(tracks, preferred: ["ja-JP", "en"])?.id == "2")
        #expect(TrackLanguage.preferredTrack(tracks, preferred: ["de", "fr-CA"])?.id == "3")
        #expect(TrackLanguage.preferredTrack(tracks, preferred: ["de"]) == nil)
        #expect(TrackLanguage.preferredTrack(tracks, preferred: []) == nil)
    }

    @Test func titlesUseTheLanguageThenTheFilesName() {
        let japanese = Locale.current.localizedString(forLanguageCode: "ja")!
        #expect(audio("1", "jpn").title(number: 1) == japanese)
        var commentary = audio("1", "jpn")
        commentary.name = "Commentary"
        #expect(commentary.title(number: 1) == "\(japanese) – Commentary")
        var vlcName = audio("1", "jpn")
        vlcName.name = "Track 2"
        #expect(vlcName.title(number: 2) == japanese)
        #expect(audio("1", nil).title(number: 3) == "Track 3")
        var named = audio("1", "und")
        named.name = "Director"
        #expect(named.title(number: 1) == "Director")
    }

    @Test func channelsAndCodec() {
        var track = audio("1", "eng")
        #expect(track.detail == nil)
        for (count, text) in [(1, "Mono"), (2, "Stereo"), (6, "5.1"), (8, "7.1"), (4, "4 channels")] {
            track.channels = count
            #expect(track.channelDescription == text)
        }
        track.channels = 6
        track.codec = "Dolby Digital Plus"
        #expect(track.detail == "5.1 · Dolby Digital Plus")
    }
}

@MainActor
@Suite("Choosing tracks")
struct TrackChoiceTests {
    private func tracks(selected: String) -> [MediaTrack] {
        [
            MediaTrack(id: "a1", kind: .audio, language: "eng", isSelected: selected == "a1"),
            MediaTrack(id: "a2", kind: .audio, language: "jpn", isSelected: selected == "a2"),
            MediaTrack(id: "v1", kind: .video, isSelected: true),
        ]
    }

    @Test func thePreferredLanguageIsChosenWhenTheTracksArrive() async {
        let engine = FakeEngine()
        let controller = PlayerController(url: URL(filePath: "/tmp/x.mp4"), startAt: 0, engine: engine)
        controller.preferredAudioLanguages = ["ja"]
        await controller.start(autoplay: false)?.value
        engine.send(.tracksChanged(tracks(selected: "a1")))
        #expect(engine.calls.contains(.selectTrack("a2")))
        #expect(controller.audioTracks.map(\.isSelected) == [false, true])
        #expect(controller.videoTracks.map(\.id) == ["v1"])

        // Only once: a later report (libVLC finding more) does not undo a choice.
        engine.calls.removeAll()
        controller.selectTrack(controller.audioTracks[0])
        engine.send(.tracksChanged(tracks(selected: "a1")))
        #expect(engine.calls == [.selectTrack("a1")])
    }

    @Test func withNoPreferenceTheFilesDefaultStays() async {
        let engine = FakeEngine()
        let controller = PlayerController(url: URL(filePath: "/tmp/x.mp4"), startAt: 0, engine: engine)
        await controller.start(autoplay: false)?.value
        engine.send(.tracksChanged(tracks(selected: "a1")))
        #expect(!engine.calls.contains { if case .selectTrack = $0 { true } else { false } })
        #expect(controller.audioTracks.first { $0.isSelected }?.id == "a1")
    }

    @Test func choosingATrackLeavesOtherKindsAlone() async {
        let engine = FakeEngine()
        let controller = PlayerController(url: URL(filePath: "/tmp/x.mp4"), startAt: 0, engine: engine)
        await controller.start(autoplay: false)?.value
        engine.send(.tracksChanged(tracks(selected: "a1")))
        controller.selectTrack(controller.audioTracks[1])
        #expect(controller.tracks.filter(\.isSelected).map(\.id) == ["a2", "v1"])
    }

    @Test func audioLanguageSetting() {
        #expect(PlayerSettings.preferredAudioLanguages(PlayerSettings.fileDefaultLanguage).isEmpty)
        #expect(PlayerSettings.preferredAudioLanguages(PlayerSettings.deviceLanguage, device: ["fr-CA", "en"]) == ["fr-CA", "en"])
        #expect(PlayerSettings.preferredAudioLanguages("ja") == ["ja"])
        for code in PlayerSettings.audioLanguageChoices {
            #expect(Locale.current.localizedString(forLanguageCode: code) != nil, "no name for \(code)")
        }
        let defaults = UserDefaults(suiteName: "TrackChoiceTests-\(UUID().uuidString)")!
        #expect(PlayerSettings.spatializeStereo(defaults))
        defaults.set(false, forKey: PlayerSettings.spatializeStereoKey)
        #expect(!PlayerSettings.spatializeStereo(defaults))
        #expect(PlayerSettings.allKeys.contains(PlayerSettings.preferredAudioLanguageKey))
        #expect(PlayerSettings.allKeys.contains(PlayerSettings.spatializeStereoKey))
    }
}
