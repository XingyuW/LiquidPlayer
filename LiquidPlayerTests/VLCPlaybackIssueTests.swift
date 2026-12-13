import Testing
import UIKit
@testable import LiquidPlayer

/// Faults of libVLC that the VLCKit engine works around.
@MainActor
@Suite("VLCKit video size", .serialized)
struct VLCPlaybackIssueTests {
    private func clip() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "VLCIssues-\(UUID().uuidString).mp4")
        try DebugTestHooks.writeVideo(to: url, seconds: 8, type: .mp4, seed: 0,
                                      audio: [])
        return url
    }

    private func window() throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        window.isHidden = false
        return window
    }

    /// libVLC's display view, inside the view libVLC adds to ours.
    private func display(in view: UIView) -> UIView? {
        view.subviews.first?.subviews.first { "\(type(of: $0))".contains("SampleBufferDisplayView") }
    }

    /// A view given its size a few milliseconds after `play()` (as the
    /// player's view is when VLCKit takes over an MP4 from AVFoundation)
    /// used to leave libVLC drawing at a fraction of it in the top-left
    /// corner for good: 160 × 90 here, in an 800 × 450 view.
    @Test(arguments: [3, 4, 5, 6, 7])
    func aViewSizedJustAfterPlayIsFilled(delay: Int) async throws {
        let url = try clip()
        defer { try? FileManager.default.removeItem(at: url) }
        let window = try window()
        defer { window.isHidden = true }
        let engine = VLCKitEngine()
        let view = engine.makeVideoView()
        window.addSubview(view)
        _ = try await engine.load(url)
        engine.play()
        try await Task.sleep(for: .milliseconds(delay))
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 450)
        try await Task.sleep(for: .milliseconds(1500))

        let shown = try #require(display(in: view), "libVLC made no display view")
        #expect(shown.frame.size == view.bounds.size)
        engine.stop()
        try await Task.sleep(for: .milliseconds(500))
    }

}
