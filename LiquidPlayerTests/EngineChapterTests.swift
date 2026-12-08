import AVFoundation
import Foundation
import Testing
@testable import LiquidPlayer

@MainActor
@Suite("AVFoundation chapter reading")
struct AVFoundationChapterTests {
    @Test func readsTheChaptersOfAGeneratedClip() async throws {
        let url = URL.temporaryDirectory.appending(path: "chapters-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try DebugTestHooks.writeVideo(to: url, seconds: 12, type: .mp4, seed: 0, chapters: [
            (title: "Intro", start: 0), (title: "Main", start: 4), (title: "End Credits", start: 9),
        ])
        let chapters = await AVFoundationEngine.chapters(of: AVURLAsset(url: url), duration: 12)
        #expect(chapters == [
            Chapter(title: "Intro", start: 0, end: 4),
            Chapter(title: "Main", start: 4, end: 9),
            Chapter(title: "End Credits", start: 9, end: 12),
        ])
    }

    @Test func aClipWithoutChaptersHasNone() async throws {
        let url = URL.temporaryDirectory.appending(path: "plain-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try DebugTestHooks.writeVideo(to: url, seconds: 2, type: .mp4, seed: 0)
        #expect(await AVFoundationEngine.chapters(of: AVURLAsset(url: url), duration: 2).isEmpty)
    }
}
