import Foundation
import Testing
@testable import LiquidPlayer

@Suite("PlaybackRouting")
struct PlaybackRoutingTests {
    @Test("AVFoundation first for native containers", arguments: [
        "clip.mp4", "clip.M4V", "Clip.MOV", "phone.3gp", "phone.3g2",
    ])
    func nativeContainers(name: String) {
        #expect(PlaybackRouting.prefersNativeEngine(for: URL(filePath: "/tmp/\(name)")))
    }

    @Test("VLCKit for everything else", arguments: [
        "film.mkv", "old.avi", "web.webm", "tv.ts", "disc.m2ts", "win.wmv", "flash.flv", "noextension",
    ])
    func otherContainers(name: String) {
        #expect(!PlaybackRouting.prefersNativeEngine(for: URL(filePath: "/tmp/\(name)")))
    }

    @MainActor
    @Test func nativeContainersFallBackToVLCKit() {
        let route = PlaybackRouting.engines(for: URL(filePath: "/tmp/clip.mp4"))
        #expect(route.primary is AVFoundationEngine)
        #expect(route.fallback?() is VLCKitEngine)
    }

    @MainActor
    @Test func otherContainersUseVLCKitWithNoFallback() {
        let route = PlaybackRouting.engines(for: URL(filePath: "/tmp/film.mkv"))
        #expect(route.primary is VLCKitEngine)
        #expect(route.fallback == nil)
    }
}
